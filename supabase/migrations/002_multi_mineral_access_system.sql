-- =============================================================================
-- Migration: 002_multi_mineral_access_system.sql
-- Description: Multi-mineral checkbox request & per-mineral passkey unlock
-- =============================================================================

-- 1. Allow NULL mineral_key on parent request/passkey rows for multi-mineral requests
ALTER TABLE public.mineral_access_requests
  ALTER COLUMN mineral_key DROP NOT NULL;

ALTER TABLE public.mineral_passkeys
  ALTER COLUMN mineral_key DROP NOT NULL;

-- Drop old single-mineral pending unique index; replaced by per-mineral junction check
DROP INDEX IF EXISTS public.idx_mineral_requests_unique_pending;

-- 2. Junction Table: Request <-> Selected Minerals
CREATE TABLE IF NOT EXISTS public.mineral_access_request_items (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  request_id uuid NOT NULL REFERENCES public.mineral_access_requests(id) ON DELETE CASCADE,
  mineral_key text NOT NULL REFERENCES public.minerals(mineral_key) ON DELETE RESTRICT,
  created_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT uq_request_mineral_item UNIQUE (request_id, mineral_key)
);

CREATE INDEX IF NOT EXISTS idx_request_items_request_id
  ON public.mineral_access_request_items (request_id);

CREATE INDEX IF NOT EXISTS idx_request_items_mineral_key
  ON public.mineral_access_request_items (mineral_key);

ALTER TABLE public.mineral_access_request_items ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Only admins can manage mineral_access_request_items"
  ON public.mineral_access_request_items;
CREATE POLICY "Only admins can manage mineral_access_request_items"
  ON public.mineral_access_request_items
  FOR ALL
  TO authenticated
  USING (public.is_admin())
  WITH CHECK (public.is_admin());

-- Backfill any existing single-mineral requests into junction table
INSERT INTO public.mineral_access_request_items (request_id, mineral_key)
SELECT id, mineral_key
FROM public.mineral_access_requests
WHERE mineral_key IS NOT NULL
ON CONFLICT (request_id, mineral_key) DO NOTHING;

-- 3. Junction Table: Passkey <-> Authorized Minerals
CREATE TABLE IF NOT EXISTS public.mineral_passkey_minerals (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  passkey_id uuid NOT NULL REFERENCES public.mineral_passkeys(id) ON DELETE CASCADE,
  mineral_key text NOT NULL REFERENCES public.minerals(mineral_key) ON DELETE CASCADE,
  created_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT uq_passkey_mineral_item UNIQUE (passkey_id, mineral_key)
);

CREATE INDEX IF NOT EXISTS idx_passkey_minerals_passkey_id
  ON public.mineral_passkey_minerals (passkey_id);

CREATE INDEX IF NOT EXISTS idx_passkey_minerals_mineral_key
  ON public.mineral_passkey_minerals (mineral_key);

ALTER TABLE public.mineral_passkey_minerals ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Only admins can manage mineral_passkey_minerals"
  ON public.mineral_passkey_minerals;
CREATE POLICY "Only admins can manage mineral_passkey_minerals"
  ON public.mineral_passkey_minerals
  FOR ALL
  TO authenticated
  USING (public.is_admin())
  WITH CHECK (public.is_admin());

-- Backfill any existing single-mineral passkeys into junction table
INSERT INTO public.mineral_passkey_minerals (passkey_id, mineral_key)
SELECT id, mineral_key
FROM public.mineral_passkeys
WHERE mineral_key IS NOT NULL
ON CONFLICT (passkey_id, mineral_key) DO NOTHING;

-- Grants (Admin via authenticated + RLS)
GRANT SELECT, INSERT, UPDATE, DELETE ON public.mineral_access_request_items TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.mineral_passkey_minerals TO authenticated;

-- -----------------------------------------------------------------------------
-- 4. Customer RPC: Submit Multi-Mineral Access Request
-- -----------------------------------------------------------------------------
DROP FUNCTION IF EXISTS public.submit_mineral_access_request(text, text);
DROP FUNCTION IF EXISTS public.submit_mineral_access_request(text, text[]);
CREATE OR REPLACE FUNCTION public.submit_mineral_access_request(
  p_email text,
  p_mineral_keys text[]
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_clean_email text;
  v_clean_keys text[];
  v_invalid_keys text[];
  v_pending_conflicts text[];
  v_new_request public.mineral_access_requests%ROWTYPE;
BEGIN
  v_clean_email := trim(coalesce(p_email, ''));

  IF v_clean_email = '' THEN
    RETURN jsonb_build_object(
      'success', false,
      'code', 'EMAIL_REQUIRED',
      'message', 'Email address is required.'
    );
  END IF;

  IF v_clean_email !~* '^[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}$' THEN
    RETURN jsonb_build_object(
      'success', false,
      'code', 'INVALID_EMAIL',
      'message', 'Please enter a valid email address.'
    );
  END IF;

  -- Deduplicate and clean requested mineral keys
  SELECT COALESCE(array_agg(DISTINCT trim(k) ORDER BY trim(k)), ARRAY[]::text[])
  INTO v_clean_keys
  FROM unnest(coalesce(p_mineral_keys, ARRAY[]::text[])) AS k
  WHERE trim(k) <> '';

  IF COALESCE(array_length(v_clean_keys, 1), 0) = 0 THEN
    RETURN jsonb_build_object(
      'success', false,
      'code', 'MINERALS_REQUIRED',
      'message', 'Please select at least one restricted mineral.'
    );
  END IF;

  -- Verify all requested keys exist and are restricted
  SELECT COALESCE(array_agg(k), ARRAY[]::text[])
  INTO v_invalid_keys
  FROM unnest(v_clean_keys) AS k
  WHERE NOT EXISTS (
    SELECT 1
    FROM public.minerals m
    WHERE m.mineral_key = k
      AND m.is_restricted = true
  );

  IF COALESCE(array_length(v_invalid_keys, 1), 0) > 0 THEN
    RETURN jsonb_build_object(
      'success', false,
      'code', 'INVALID_MINERALS',
      'message', 'One or more selected minerals are invalid or unrestricted.'
    );
  END IF;

  -- Prevent duplicate Pending requests for the same email and any selected mineral
  SELECT COALESCE(array_agg(DISTINCT ri.mineral_key ORDER BY ri.mineral_key), ARRAY[]::text[])
  INTO v_pending_conflicts
  FROM public.mineral_access_requests r
  JOIN public.mineral_access_request_items ri ON ri.request_id = r.id
  WHERE r.normalized_email = lower(v_clean_email)
    AND r.status = 'Pending'
    AND ri.mineral_key = ANY(v_clean_keys);

  IF COALESCE(array_length(v_pending_conflicts, 1), 0) > 0 THEN
    RETURN jsonb_build_object(
      'success', false,
      'code', 'DUPLICATE_PENDING',
      'pending_minerals', to_jsonb(v_pending_conflicts),
      'message', 'A pending access request already exists for this email covering: ' || array_to_string(v_pending_conflicts, ', ') || '. Please wait for administrator review or deselect already-pending minerals.'
    );
  END IF;

  INSERT INTO public.mineral_access_requests (
    customer_email,
    mineral_key,
    status
  )
  VALUES (
    v_clean_email,
    v_clean_keys[1],
    'Pending'
  )
  RETURNING * INTO v_new_request;

  INSERT INTO public.mineral_access_request_items (request_id, mineral_key)
  SELECT v_new_request.id, k
  FROM unnest(v_clean_keys) AS k
  ON CONFLICT (request_id, mineral_key) DO NOTHING;

  RETURN jsonb_build_object(
    'success', true,
    'code', 'CREATED',
    'message', 'Your access request for ' || array_length(v_clean_keys, 1) || ' mineral(s) has been submitted (Status: Pending).',
    'request_id', v_new_request.id,
    'status', v_new_request.status,
    'mineral_keys', to_jsonb(v_clean_keys),
    'requested_at', v_new_request.requested_at
  );
END;
$$;

-- -----------------------------------------------------------------------------
-- 5. Customer RPC: Check Own Request Statuses (scoped to exact email)
-- -----------------------------------------------------------------------------
DROP FUNCTION IF EXISTS public.get_customer_request_status(text, text);
CREATE OR REPLACE FUNCTION public.get_customer_request_status(
  p_email text,
  p_mineral_key text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_clean_email text;
  v_req RECORD;
  v_has_active_passkey boolean := false;
  v_minerals text[];
BEGIN
  v_clean_email := lower(trim(coalesce(p_email, '')));
  IF v_clean_email = '' THEN
    RETURN jsonb_build_object('found', false);
  END IF;

  SELECT r.id, r.status, r.requested_at, r.reviewed_at, r.rejection_reason
  INTO v_req
  FROM public.mineral_access_requests r
  WHERE r.normalized_email = v_clean_email
    AND (
      p_mineral_key IS NULL
      OR trim(p_mineral_key) = ''
      OR EXISTS (
        SELECT 1
        FROM public.mineral_access_request_items ri
        WHERE ri.request_id = r.id
          AND ri.mineral_key = trim(p_mineral_key)
      )
    )
  ORDER BY r.requested_at DESC
  LIMIT 1;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('found', false);
  END IF;

  SELECT COALESCE(array_agg(ri.mineral_key ORDER BY m.sort_order, ri.mineral_key), ARRAY[]::text[])
  INTO v_minerals
  FROM public.mineral_access_request_items ri
  JOIN public.minerals m ON m.mineral_key = ri.mineral_key
  WHERE ri.request_id = v_req.id;

  SELECT EXISTS (
    SELECT 1
    FROM public.mineral_passkeys p
    WHERE p.request_id = v_req.id
      AND p.status = 'Active'
      AND p.expires_at > now()
  ) INTO v_has_active_passkey;

  RETURN jsonb_build_object(
    'found', true,
    'request_id', v_req.id,
    'status', v_req.status,
    'mineral_keys', to_jsonb(v_minerals),
    'requested_at', v_req.requested_at,
    'reviewed_at', v_req.reviewed_at,
    'rejection_reason', v_req.rejection_reason,
    'has_active_passkey', v_has_active_passkey
  );
END;
$$;

-- -----------------------------------------------------------------------------
-- 6. Admin RPC: Issue Passkey for Approved Multi-Mineral Request
-- -----------------------------------------------------------------------------
DROP FUNCTION IF EXISTS public.admin_issue_passkey(uuid, integer, text);
DROP FUNCTION IF EXISTS public.admin_issue_passkey(uuid, integer, text, timestamptz);
CREATE OR REPLACE FUNCTION public.admin_issue_passkey(
  p_request_id uuid,
  p_expires_in_days integer DEFAULT 30,
  p_custom_passkey text DEFAULT NULL,
  p_expires_at timestamptz DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_req public.mineral_access_requests%ROWTYPE;
  v_mineral_keys text[];
  v_alphabet text := 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
  v_bytes bytea;
  v_raw text := '';
  v_plain_passkey text;
  v_normalized text;
  v_hash text;
  v_hint text;
  v_expires_at timestamptz;
  v_pk public.mineral_passkeys%ROWTYPE;
  i integer;
BEGIN
  IF NOT public.is_admin() THEN
    RAISE EXCEPTION 'Unauthorized: Administrator privileges required';
  END IF;

  IF p_expires_at IS NOT NULL THEN
    IF p_expires_at <= now() THEN
      RETURN jsonb_build_object(
        'success', false,
        'message', 'Custom expiry date and time must be in the future.'
      );
    END IF;
    v_expires_at := p_expires_at;
  ELSE
    IF p_expires_in_days IS NULL OR p_expires_in_days < 1 OR p_expires_in_days > 3650 THEN
      RETURN jsonb_build_object(
        'success', false,
        'message', 'Expiry days must be between 1 and 3650.'
      );
    END IF;
    v_expires_at := now() + make_interval(days => p_expires_in_days);
  END IF;

  SELECT * INTO v_req
  FROM public.mineral_access_requests
  WHERE id = p_request_id;

  IF NOT FOUND THEN
    RETURN jsonb_build_object(
      'success', false,
      'message', 'Access request not found.'
    );
  END IF;

  IF v_req.status = 'Rejected' THEN
    RETURN jsonb_build_object(
      'success', false,
      'message', 'Cannot issue a passkey for a rejected request. Approve it first.'
    );
  END IF;

  SELECT COALESCE(array_agg(ri.mineral_key ORDER BY m.sort_order, ri.mineral_key), ARRAY[]::text[])
  INTO v_mineral_keys
  FROM public.mineral_access_request_items ri
  JOIN public.minerals m ON m.mineral_key = ri.mineral_key
  WHERE ri.request_id = p_request_id;

  IF COALESCE(array_length(v_mineral_keys, 1), 0) = 0 AND v_req.mineral_key IS NOT NULL THEN
    v_mineral_keys := ARRAY[v_req.mineral_key];
  END IF;

  IF COALESCE(array_length(v_mineral_keys, 1), 0) = 0 THEN
    RETURN jsonb_build_object(
      'success', false,
      'message', 'This request has no selected minerals associated with it.'
    );
  END IF;

  -- Approve automatically if still Pending
  IF v_req.status = 'Pending' THEN
    UPDATE public.mineral_access_requests
    SET status = 'Approved',
        reviewed_at = now(),
        reviewed_by = auth.uid()
    WHERE id = p_request_id;
  END IF;

  -- Generate cryptographically random server-side passkey or normalize custom key
  IF coalesce(trim(p_custom_passkey), '') = '' THEN
    v_bytes := gen_random_bytes(12);
    FOR i IN 0..11 LOOP
      v_raw := v_raw || substr(v_alphabet, (get_byte(v_bytes, i) % length(v_alphabet)) + 1, 1);
    END LOOP;
    v_plain_passkey := 'ALM-' || substr(v_raw, 1, 4) || '-' || substr(v_raw, 5, 4) || '-' || substr(v_raw, 9, 4);
  ELSE
    v_plain_passkey := upper(trim(p_custom_passkey));
    IF length(v_plain_passkey) < 8 THEN
      RETURN jsonb_build_object(
        'success', false,
        'message', 'Custom passkey must be at least 8 characters.'
      );
    END IF;
  END IF;

  v_normalized := upper(trim(v_plain_passkey));
  v_hash := encode(digest('alamri_mineral_pk_v1:' || v_normalized, 'sha256'), 'hex');
  v_hint := '••••-' || right(v_normalized, 4);

  -- Revoke any previous active passkey for this same request
  UPDATE public.mineral_passkeys
  SET status = 'Revoked',
      revoked_at = now(),
      revoked_by = auth.uid(),
      revoke_reason = 'Superseded by newly issued passkey'
  WHERE request_id = p_request_id
    AND status = 'Active';

  INSERT INTO public.mineral_passkeys (
    request_id,
    mineral_key,
    customer_email,
    passkey_hash,
    passkey_hint,
    status,
    issued_by,
    expires_at
  )
  VALUES (
    p_request_id,
    v_mineral_keys[1],
    v_req.customer_email,
    v_hash,
    v_hint,
    'Active',
    auth.uid(),
    v_expires_at
  )
  RETURNING * INTO v_pk;

  INSERT INTO public.mineral_passkey_minerals (passkey_id, mineral_key)
  SELECT v_pk.id, k
  FROM unnest(v_mineral_keys) AS k
  ON CONFLICT (passkey_id, mineral_key) DO NOTHING;

  RETURN jsonb_build_object(
    'success', true,
    'passkey_id', v_pk.id,
    'plain_passkey', v_plain_passkey,
    'passkey_hint', v_pk.passkey_hint,
    'mineral_keys', to_jsonb(v_mineral_keys),
    'customer_email', v_pk.customer_email,
    'expires_at', v_pk.expires_at
  );
END;
$$;

-- -----------------------------------------------------------------------------
-- 7. Customer RPC: Verify Passkey & Unlock ONLY Approved Minerals for Email+Key
-- -----------------------------------------------------------------------------
DROP FUNCTION IF EXISTS public.verify_and_unlock_minerals(text, text);
CREATE OR REPLACE FUNCTION public.verify_and_unlock_minerals(
  p_email text,
  p_passkey text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_clean_email text;
  v_normalized_passkey text;
  v_hash text;
  v_pk public.mineral_passkeys%ROWTYPE;
  v_req public.mineral_access_requests%ROWTYPE;
  v_minerals jsonb;
BEGIN
  v_clean_email := lower(trim(coalesce(p_email, '')));
  v_normalized_passkey := upper(trim(coalesce(p_passkey, '')));

  IF v_clean_email = '' THEN
    RETURN jsonb_build_object(
      'valid', false,
      'code', 'EMAIL_REQUIRED',
      'message', 'Please enter your email address.'
    );
  END IF;

  IF v_clean_email !~* '^[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}$' THEN
    RETURN jsonb_build_object(
      'valid', false,
      'code', 'INVALID_EMAIL',
      'message', 'Please enter a valid email address.'
    );
  END IF;

  IF v_normalized_passkey = '' THEN
    RETURN jsonb_build_object(
      'valid', false,
      'code', 'PASSKEY_REQUIRED',
      'message', 'Please enter your passkey.'
    );
  END IF;

  v_hash := encode(digest('alamri_mineral_pk_v1:' || v_normalized_passkey, 'sha256'), 'hex');

  SELECT * INTO v_pk
  FROM public.mineral_passkeys
  WHERE passkey_hash = v_hash
  LIMIT 1;

  IF NOT FOUND THEN
    RETURN jsonb_build_object(
      'valid', false,
      'code', 'INVALID_PASSKEY',
      'message', 'Invalid passkey.'
    );
  END IF;

  IF v_pk.normalized_email <> v_clean_email THEN
    RETURN jsonb_build_object(
      'valid', false,
      'code', 'EMAIL_MISMATCH',
      'message', 'Email address does not match this passkey.'
    );
  END IF;

  IF v_pk.status = 'Revoked' THEN
    RETURN jsonb_build_object(
      'valid', false,
      'code', 'REVOKED',
      'message', 'This passkey has been revoked by an administrator.'
    );
  END IF;

  IF v_pk.status = 'Expired' OR v_pk.expires_at <= now() THEN
    IF v_pk.status = 'Active' THEN
      UPDATE public.mineral_passkeys SET status = 'Expired' WHERE id = v_pk.id;
    END IF;
    RETURN jsonb_build_object(
      'valid', false,
      'code', 'EXPIRED',
      'message', 'This passkey has expired. Please submit a new access request.'
    );
  END IF;

  SELECT * INTO v_req
  FROM public.mineral_access_requests
  WHERE id = v_pk.request_id;

  IF NOT FOUND OR v_req.status <> 'Approved' THEN
    RETURN jsonb_build_object(
      'valid', false,
      'code', 'NOT_APPROVED',
      'message', 'This access request is not approved.'
    );
  END IF;

  UPDATE public.mineral_passkeys
  SET last_used_at = now(),
      use_count = use_count + 1
  WHERE id = v_pk.id;

  SELECT COALESCE(
    jsonb_agg(
      jsonb_build_object(
        'mineral_key', m.mineral_key,
        'name_en', m.name_en,
        'name_ar', m.name_ar,
        'button_label_ar', m.button_label_ar,
        'description', md.description,
        'photo_asset', md.photo_asset,
        'icon_asset', md.icon_asset
      )
      ORDER BY m.sort_order, m.mineral_key
    ),
    '[]'::jsonb
  )
  INTO v_minerals
  FROM public.mineral_passkey_minerals pm
  JOIN public.minerals m ON m.mineral_key = pm.mineral_key
  JOIN public.mineral_details md ON md.mineral_key = m.mineral_key
  WHERE pm.passkey_id = v_pk.id;

  RETURN jsonb_build_object(
    'valid', true,
    'code', 'AUTHORIZED',
    'message', 'Access granted.',
    'customer_email', v_pk.customer_email,
    'expires_at', v_pk.expires_at,
    'minerals', v_minerals
  );
END;
$$;

-- Keep verify_and_unlock_mineral updated to also check mineral_passkey_minerals
DROP FUNCTION IF EXISTS public.verify_and_unlock_mineral(text, text, text);
CREATE OR REPLACE FUNCTION public.verify_and_unlock_mineral(
  p_mineral_key text,
  p_passkey text,
  p_email text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_res jsonb;
  v_matched jsonb;
  v_email_to_use text;
  v_hash text;
  v_pk_email text;
BEGIN
  v_email_to_use := trim(coalesce(p_email, ''));
  IF v_email_to_use = '' THEN
    v_hash := encode(digest('alamri_mineral_pk_v1:' || upper(trim(coalesce(p_passkey, ''))), 'sha256'), 'hex');
    SELECT customer_email INTO v_pk_email FROM public.mineral_passkeys WHERE passkey_hash = v_hash LIMIT 1;
    v_email_to_use := coalesce(v_pk_email, '');
  END IF;

  v_res := public.verify_and_unlock_minerals(v_email_to_use, p_passkey);
  IF COALESCE((v_res->>'valid')::boolean, false) = false THEN
    RETURN v_res;
  END IF;

  SELECT elem INTO v_matched
  FROM jsonb_array_elements(v_res->'minerals') AS elem
  WHERE elem->>'mineral_key' = p_mineral_key
  LIMIT 1;

  IF v_matched IS NULL THEN
    RETURN jsonb_build_object(
      'valid', false,
      'code', 'MINERAL_NOT_AUTHORIZED',
      'message', 'Your passkey does not authorize access to this mineral.'
    );
  END IF;

  RETURN jsonb_build_object(
    'valid', true,
    'code', 'AUTHORIZED',
    'message', 'Access granted.',
    'customer_email', v_res->>'customer_email',
    'expires_at', v_res->>'expires_at',
    'mineral', v_matched
  );
END;
$$;

-- -----------------------------------------------------------------------------
-- 8. Execute Grants & Realtime Publication
-- -----------------------------------------------------------------------------
REVOKE ALL ON FUNCTION public.submit_mineral_access_request(text, text[]) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.submit_mineral_access_request(text, text[]) TO anon, authenticated;

REVOKE ALL ON FUNCTION public.get_customer_request_status(text, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_customer_request_status(text, text) TO anon, authenticated;

REVOKE ALL ON FUNCTION public.verify_and_unlock_minerals(text, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.verify_and_unlock_minerals(text, text) TO anon, authenticated;

REVOKE ALL ON FUNCTION public.verify_and_unlock_mineral(text, text, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.verify_and_unlock_mineral(text, text, text) TO anon, authenticated;

REVOKE ALL ON FUNCTION public.admin_issue_passkey(uuid, integer, text, timestamptz) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.admin_issue_passkey(uuid, integer, text, timestamptz) TO authenticated;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_publication_tables
    WHERE pubname = 'supabase_realtime' AND schemaname = 'public' AND tablename = 'mineral_access_request_items'
  ) THEN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.mineral_access_request_items;
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_publication_tables
    WHERE pubname = 'supabase_realtime' AND schemaname = 'public' AND tablename = 'mineral_passkey_minerals'
  ) THEN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.mineral_passkey_minerals;
  END IF;
END $$;

NOTIFY pgrst, 'reload schema';
