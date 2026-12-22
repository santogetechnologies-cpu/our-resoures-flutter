-- =============================================================================
-- Migration 011: Single Combined Mineral Request, One-Click Approval,
--                Single Passkey & Single Email Architecture
--
-- Fixes the root cause where multi-mineral guest requests inserted N separate
-- rows in `mineral_location_access_requests`, causing N admin rows, N passkeys,
-- and N approval emails.
--
-- Key improvements:
--   1. Adds `requested_minerals text[]`, `submission_group_id uuid`, and
--      `consolidated_into_id uuid` to `public.mineral_location_access_requests`.
--   2. Backfills `requested_minerals` for all existing rows and safely
--      consolidates same-transaction split Pending rows (WITHOUT deleting any
--      historical rows or losing audit logs).
--   3. Updates `submit_guest_mineral_access_request` to insert ONE combined row
--      containing ALL selected minerals + ONE audit log entry.
--   4. Adds atomic `admin_approve_combined_location_request` RPC (with FOR
--      UPDATE row locking + duplicate-approval idempotency).
--   5. Updates `_resolve_active_mineral_session`, `verify_guest_passkey`,
--      `admin_review_location_access_request`, and
--      `admin_delete_location_access_request` to authorize ALL minerals inside
--      `requested_minerals` under one single-user passkey & session.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. Schema Extensions on mineral_location_access_requests
-- -----------------------------------------------------------------------------
ALTER TABLE public.mineral_location_access_requests
  ADD COLUMN IF NOT EXISTS requested_minerals text[] NOT NULL DEFAULT ARRAY[]::text[],
  ADD COLUMN IF NOT EXISTS submission_group_id uuid NULL,
  ADD COLUMN IF NOT EXISTS consolidated_into_id uuid NULL
    REFERENCES public.mineral_location_access_requests(id) ON DELETE SET NULL;

CREATE INDEX IF NOT EXISTS idx_loc_access_requested_minerals
  ON public.mineral_location_access_requests USING GIN (requested_minerals);

CREATE INDEX IF NOT EXISTS idx_loc_access_consolidated
  ON public.mineral_location_access_requests (consolidated_into_id)
  WHERE consolidated_into_id IS NULL;

-- Backfill requested_minerals for existing rows
UPDATE public.mineral_location_access_requests
SET requested_minerals = ARRAY[mineral_key]
WHERE coalesce(array_length(requested_minerals, 1), 0) = 0
  AND mineral_key IS NOT NULL;

-- Tag grouped Approved requests sharing a passkey_id cleanly without deleting
UPDATE public.mineral_location_access_requests
SET submission_group_id = coalesce(submission_group_id, passkey_id, id)
WHERE submission_group_id IS NULL;

-- Safely consolidate genuine same-transaction split Pending rows produced by
-- the legacy FOREACH loop (only identical normalized email, user_name, mobile,
-- notes, and exact transaction timestamp `requested_at`, never unrelated rows).
DO $$
DECLARE
  v_grp record;
BEGIN
  FOR v_grp IN
    SELECT
      min(id::text)::uuid AS primary_id,
      array_agg(DISTINCT mineral_key ORDER BY mineral_key) AS combined_minerals,
      array_agg(id) AS all_ids
    FROM public.mineral_location_access_requests
    WHERE status = 'Pending'
      AND consolidated_into_id IS NULL
    GROUP BY
      customer_email_normalized,
      user_name,
      coalesce(mobile_number, ''),
      coalesce(request_notes, ''),
      requested_at
    HAVING count(*) > 1
  LOOP
    UPDATE public.mineral_location_access_requests
    SET requested_minerals = v_grp.combined_minerals,
        submission_group_id = v_grp.primary_id
    WHERE id = v_grp.primary_id;

    UPDATE public.mineral_location_access_requests
    SET consolidated_into_id = v_grp.primary_id,
        submission_group_id = v_grp.primary_id
    WHERE id = ANY(v_grp.all_ids)
      AND id <> v_grp.primary_id;

    -- Re-link audit & email notification logs to primary combined request ID
    UPDATE public.mineral_location_access_logs
    SET request_id = v_grp.primary_id,
        details = details || jsonb_build_object('consolidated_from_request_id', request_id)
    WHERE request_id = ANY(v_grp.all_ids)
      AND request_id <> v_grp.primary_id;

    UPDATE public.email_notification_logs
    SET related_request_id = v_grp.primary_id
    WHERE related_request_id = ANY(v_grp.all_ids)
      AND related_request_id <> v_grp.primary_id;
  END LOOP;
END
$$;

-- -----------------------------------------------------------------------------
-- 2. Submit ONE Combined Guest Mineral Access Request (Name + Phone + Email + Minerals[])
-- -----------------------------------------------------------------------------
DROP FUNCTION IF EXISTS public.submit_guest_mineral_access_request(text, text, text, text[], text, text);
CREATE OR REPLACE FUNCTION public.submit_guest_mineral_access_request(
  p_full_name text,
  p_phone_number text,
  p_email text,
  p_mineral_keys text[] DEFAULT NULL,
  p_primary_location_key text DEFAULT NULL,
  p_notes text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, extensions
AS $$
DECLARE
  v_name text := trim(coalesce(p_full_name, ''));
  v_phone text := trim(coalesce(p_phone_number, ''));
  v_phone_digits text := regexp_replace(trim(coalesce(p_phone_number, '')), '[^0-9]', '', 'g');
  v_email text := lower(trim(coalesce(p_email, '')));
  v_notes text := trim(coalesce(p_notes, ''));
  v_keys text[] := ARRAY[]::text[];
  v_pending_minerals text[] := ARRAY[]::text[];
  v_new_keys text[] := ARRAY[]::text[];
  v_skipped_minerals text[] := ARRAY[]::text[];
  v_primary_loc public.restricted_mineral_locations%ROWTYPE;
  v_target_loc public.restricted_mineral_locations%ROWTYPE;
  v_created public.mineral_location_access_requests%ROWTYPE;
  v_k text;
BEGIN
  IF length(v_name) < 2 THEN
    RETURN jsonb_build_object(
      'success', false,
      'code', 'NAME_REQUIRED',
      'message', 'Full name is required (at least 2 characters).'
    );
  END IF;

  IF v_phone = '' OR length(v_phone_digits) < 8 OR length(v_phone_digits) > 15 THEN
    RETURN jsonb_build_object(
      'success', false,
      'code', 'INVALID_PHONE',
      'message', 'Please enter a valid phone number (8 to 15 digits).'
    );
  END IF;

  IF v_email = '' OR v_email !~ '^[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}$' THEN
    RETURN jsonb_build_object(
      'success', false,
      'code', 'INVALID_EMAIL',
      'message', 'Please enter a valid email address.'
    );
  END IF;

  IF v_notes = '' THEN
    RETURN jsonb_build_object(
      'success', false,
      'code', 'NOTES_REQUIRED',
      'message', 'Purpose / request note is required.'
    );
  END IF;

  IF p_mineral_keys IS NULL OR coalesce(array_length(p_mineral_keys, 1), 0) = 0 THEN
    SELECT coalesce(array_agg(m.mineral_key ORDER BY m.sort_order), ARRAY[]::text[])
    INTO v_keys
    FROM public.minerals m
    WHERE m.is_restricted = true;
  ELSE
    SELECT coalesce(array_agg(t.mk ORDER BY t.first_ord), ARRAY[]::text[])
    INTO v_keys
    FROM (
      SELECT trim(u.k) AS mk, min(u.ord) AS first_ord
      FROM unnest(p_mineral_keys) WITH ORDINALITY AS u(k, ord)
      INNER JOIN public.minerals m
        ON m.mineral_key = trim(u.k) AND m.is_restricted = true
      WHERE trim(u.k) <> ''
      GROUP BY trim(u.k)
    ) t;
  END IF;

  IF coalesce(array_length(v_keys, 1), 0) = 0 THEN
    RETURN jsonb_build_object(
      'success', false,
      'code', 'INVALID_SELECTION',
      'message', 'Please select at least one restricted mineral.'
    );
  END IF;

  -- Check all currently Pending minerals for this email address
  SELECT coalesce(array_agg(DISTINCT pm), ARRAY[]::text[])
  INTO v_pending_minerals
  FROM public.mineral_location_access_requests r,
       unnest(
         CASE
           WHEN coalesce(array_length(r.requested_minerals, 1), 0) > 0 THEN r.requested_minerals
           ELSE ARRAY[r.mineral_key]
         END
       ) AS pm
  WHERE r.customer_email_normalized = v_email
    AND r.status = 'Pending'
    AND r.consolidated_into_id IS NULL;

  FOREACH v_k IN ARRAY v_keys LOOP
    IF v_k = ANY(v_pending_minerals) THEN
      v_skipped_minerals := array_append(v_skipped_minerals, v_k);
    ELSE
      v_new_keys := array_append(v_new_keys, v_k);
    END IF;
  END LOOP;

  IF coalesce(array_length(v_new_keys, 1), 0) = 0 THEN
    RETURN jsonb_build_object(
      'success', false,
      'code', 'DUPLICATE_PENDING',
      'status', 'Pending',
      'skipped_minerals', to_jsonb(v_skipped_minerals),
      'message', 'A pending access request already exists for this email address and selected mineral(s). Please wait for administrator approval.'
    );
  END IF;

  -- Resolve primary location for the primary mineral
  IF trim(coalesce(p_primary_location_key, '')) <> '' THEN
    SELECT * INTO v_primary_loc
    FROM public.restricted_mineral_locations
    WHERE location_key = trim(coalesce(p_primary_location_key, ''));
  END IF;

  IF v_primary_loc.location_key IS NOT NULL AND v_primary_loc.mineral_key = ANY(v_new_keys) THEN
    v_target_loc := v_primary_loc;
  ELSE
    SELECT * INTO v_target_loc
    FROM public.restricted_mineral_locations
    WHERE mineral_key = v_new_keys[1]
    ORDER BY sort_index ASC
    LIMIT 1;
  END IF;

  IF v_target_loc.location_key IS NULL THEN
    RETURN jsonb_build_object(
      'success', false,
      'code', 'NO_LOCATIONS_CONFIGURED',
      'message', 'No restricted location found for selected minerals.'
    );
  END IF;

  -- Insert ONE combined request containing ALL selected minerals
  INSERT INTO public.mineral_location_access_requests (
    user_id,
    user_name,
    user_email,
    mobile_number,
    mineral_key,
    requested_minerals,
    location_key,
    location_name,
    region,
    request_notes,
    status
  )
  VALUES (
    NULL,
    v_name,
    v_email,
    v_phone,
    v_target_loc.mineral_key,
    v_new_keys,
    v_target_loc.location_key,
    v_target_loc.location_name,
    v_target_loc.region,
    v_notes,
    'Pending'
  )
  RETURNING * INTO v_created;

  UPDATE public.mineral_location_access_requests
  SET submission_group_id = v_created.id
  WHERE id = v_created.id;

  -- Insert ONE audit log event for the combined request
  INSERT INTO public.mineral_location_access_logs (
    request_id,
    user_id,
    user_name,
    user_email,
    mineral_key,
    location_key,
    action,
    actor_id,
    details
  )
  VALUES (
    v_created.id,
    NULL,
    v_name,
    v_email,
    CASE
      WHEN array_length(v_new_keys, 1) = 1 THEN v_new_keys[1]
      ELSE array_to_string(v_new_keys, ', ')
    END,
    v_created.location_key,
    'REQUEST_SUBMITTED',
    NULL,
    jsonb_build_object(
      'mobile_number', v_phone,
      'location_name', v_target_loc.location_name,
      'region', v_target_loc.region,
      'requested_minerals', to_jsonb(v_new_keys),
      'mineral_count', array_length(v_new_keys, 1),
      'guest_request', true
    )
  );

  RETURN jsonb_build_object(
    'success', true,
    'code', 'REQUEST_SUBMITTED',
    'status', 'Pending',
    'request_id', v_created.id,
    'requested_minerals', to_jsonb(v_new_keys),
    'created_request_ids', jsonb_build_array(v_created.id),
    'created_minerals', to_jsonb(v_new_keys),
    'skipped_minerals', to_jsonb(v_skipped_minerals),
    'message', 'Your access request has been submitted successfully. You will receive an email after administrator approval.'
  );
END;
$$;

REVOKE ALL ON FUNCTION public.submit_guest_mineral_access_request(text, text, text, text[], text, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.submit_guest_mineral_access_request(text, text, text, text[], text, text)
  TO anon, authenticated, service_role;

-- -----------------------------------------------------------------------------
-- 3. Atomic Single-Approval RPC (One Passkey + Complete Mineral List + Audit Log)
-- -----------------------------------------------------------------------------
DROP FUNCTION IF EXISTS public.admin_approve_combined_location_request(uuid, text, text, timestamptz, uuid, text, boolean);
CREATE OR REPLACE FUNCTION public.admin_approve_combined_location_request(
  p_request_id uuid,
  p_passkey_hash text,
  p_passkey_hint text,
  p_expires_at timestamptz,
  p_admin_id uuid DEFAULT NULL,
  p_admin_response text DEFAULT NULL,
  p_force_reissue boolean DEFAULT false
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, extensions
AS $$
DECLARE
  v_actor uuid := coalesce(p_admin_id, auth.uid());
  v_req public.mineral_location_access_requests%ROWTYPE;
  v_existing_pk public.mineral_passkeys%ROWTYPE;
  v_minerals text[];
  v_pk public.mineral_passkeys%ROWTYPE;
  v_mk text;
  v_note text := coalesce(
    nullif(trim(coalesce(p_admin_response, '')), ''),
    'Mineral coordinate access approved. Enter the emailed passkey once to unlock all approved minerals.'
  );
BEGIN
  IF auth.role() <> 'service_role' AND NOT public.is_admin() THEN
    RAISE EXCEPTION 'Unauthorized: Administrator privileges required';
  END IF;

  IF p_expires_at IS NULL OR p_expires_at <= now() THEN
    RETURN jsonb_build_object(
      'success', false,
      'message', 'Passkey expiry date and time must be in the future.'
    );
  END IF;

  -- Lock combined request row to prevent race-condition double approvals
  SELECT * INTO v_req
  FROM public.mineral_location_access_requests
  WHERE id = p_request_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RETURN jsonb_build_object(
      'success', false,
      'message', 'Mineral access request not found.'
    );
  END IF;

  IF v_req.consolidated_into_id IS NOT NULL THEN
    RETURN jsonb_build_object(
      'success', false,
      'message', 'This legacy split row was consolidated into request ' || v_req.consolidated_into_id::text || '.'
    );
  END IF;

  IF v_req.user_id IS NOT NULL AND v_actor IS NOT NULL AND v_req.user_id = v_actor THEN
    RETURN jsonb_build_object(
      'success', false,
      'message', 'Admins cannot approve their own requests.'
    );
  END IF;

  v_minerals := CASE
    WHEN coalesce(array_length(v_req.requested_minerals, 1), 0) > 0 THEN v_req.requested_minerals
    ELSE ARRAY[v_req.mineral_key]
  END;

  -- Prevent duplicate passkey & duplicate email if already approved with an Active passkey
  IF NOT coalesce(p_force_reissue, false)
     AND v_req.status = 'Approved'
     AND v_req.passkey_id IS NOT NULL THEN
    SELECT * INTO v_existing_pk
    FROM public.mineral_passkeys
    WHERE id = v_req.passkey_id;

    IF FOUND AND v_existing_pk.status = 'Active' AND v_existing_pk.expires_at > now() THEN
      RETURN jsonb_build_object(
        'success', true,
        'already_approved', true,
        'duplicate_prevented', true,
        'request_id', v_req.id,
        'passkey_id', v_existing_pk.id,
        'passkey_hint', v_existing_pk.passkey_hint,
        'expires_at', v_existing_pk.expires_at,
        'requested_minerals', to_jsonb(v_minerals),
        'message', 'Request is already approved with an active passkey. Duplicate passkey and email prevented.'
      );
    END IF;
  END IF;

  -- Revoke previous active passkey & sessions if re-approving or reissuing
  IF v_req.passkey_id IS NOT NULL THEN
    UPDATE public.mineral_passkeys
    SET status = 'Revoked',
        revoked_at = coalesce(revoked_at, now()),
        revoked_by = coalesce(revoked_by, v_actor),
        revoke_reason = 'Superseded by newly issued passkey'
    WHERE id = v_req.passkey_id
      AND status = 'Active';

    UPDATE public.mineral_access_sessions
    SET revoked_at = now()
    WHERE passkey_id = v_req.passkey_id
      AND revoked_at IS NULL;
  END IF;

  -- Create ONE unique passkey covering all requested minerals
  INSERT INTO public.mineral_passkeys (
    request_id,
    location_request_id,
    user_id,
    mineral_key,
    customer_email,
    passkey_hash,
    passkey_hint,
    status,
    issued_by,
    issued_at,
    expires_at
  )
  VALUES (
    NULL,
    v_req.id,
    v_req.user_id,
    v_minerals[1],
    trim(v_req.user_email),
    p_passkey_hash,
    p_passkey_hint,
    'Active',
    v_actor,
    now(),
    p_expires_at
  )
  RETURNING * INTO v_pk;

  FOREACH v_mk IN ARRAY v_minerals LOOP
    INSERT INTO public.mineral_passkey_minerals (passkey_id, mineral_key)
    VALUES (v_pk.id, v_mk)
    ON CONFLICT (passkey_id, mineral_key) DO NOTHING;
  END LOOP;

  -- Update the single combined request to Approved
  UPDATE public.mineral_location_access_requests
  SET status = 'Approved',
      reviewed_at = now(),
      reviewed_by = v_actor,
      admin_response = v_note,
      requires_passkey = true,
      passkey_id = v_pk.id,
      passkey_verified_at = NULL
  WHERE id = v_req.id;

  -- Record ONE approval log entry and ONE passkey generation log entry
  INSERT INTO public.mineral_location_access_logs (
    request_id, user_id, user_name, user_email, mineral_key, location_key, action, actor_id, details
  )
  VALUES
    (
      v_req.id,
      v_req.user_id,
      v_req.user_name,
      v_req.user_email,
      CASE WHEN array_length(v_minerals, 1) = 1 THEN v_minerals[1] ELSE array_to_string(v_minerals, ', ') END,
      v_req.location_key,
      'APPROVED',
      v_actor,
      jsonb_build_object(
        'admin_response', v_note,
        'passkey_id', v_pk.id,
        'passkey_hint', v_pk.passkey_hint,
        'expires_at', v_pk.expires_at,
        'approved_minerals', to_jsonb(v_minerals)
      )
    ),
    (
      v_req.id,
      v_req.user_id,
      v_req.user_name,
      v_req.user_email,
      CASE WHEN array_length(v_minerals, 1) = 1 THEN v_minerals[1] ELSE array_to_string(v_minerals, ', ') END,
      v_req.location_key,
      'PASSKEY_GENERATED',
      v_actor,
      jsonb_build_object(
        'passkey_id', v_pk.id,
        'passkey_hint', v_pk.passkey_hint,
        'expires_at', v_pk.expires_at,
        'approved_minerals', to_jsonb(v_minerals)
      )
    );

  RETURN jsonb_build_object(
    'success', true,
    'already_approved', false,
    'duplicate_prevented', false,
    'request_id', v_req.id,
    'customer_id', v_req.user_id,
    'customer_name', v_req.user_name,
    'customer_email', trim(v_req.user_email),
    'location_name', v_req.location_name,
    'region', v_req.region,
    'passkey_id', v_pk.id,
    'passkey_hint', v_pk.passkey_hint,
    'expires_at', v_pk.expires_at,
    'requested_minerals', to_jsonb(v_minerals),
    'admin_response', v_note
  );
END;
$$;

REVOKE ALL ON FUNCTION public.admin_approve_combined_location_request(uuid, text, text, timestamptz, uuid, text, boolean) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_approve_combined_location_request(uuid, text, text, timestamptz, uuid, text, boolean)
  TO authenticated, service_role;

-- -----------------------------------------------------------------------------
-- 4. Update _resolve_active_mineral_session to unnest requested_minerals[]
-- -----------------------------------------------------------------------------
DROP FUNCTION IF EXISTS public._resolve_active_mineral_session(text, text);
CREATE OR REPLACE FUNCTION public._resolve_active_mineral_session(
  p_session_token text,
  p_device_id text DEFAULT NULL
)
RETURNS TABLE (
  session_id uuid,
  passkey_id uuid,
  customer_email text,
  customer_name text,
  passkey_hint text,
  passkey_status text,
  expires_at timestamptz,
  approved_minerals text[]
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, extensions
AS $$
DECLARE
  v_clean_token text := trim(coalesce(p_session_token, ''));
  v_clean_device text := trim(coalesce(p_device_id, ''));
  v_token_hash text;
  v_device_hash text;
  v_sess public.mineral_access_sessions%ROWTYPE;
  v_pk public.mineral_passkeys%ROWTYPE;
  v_minerals text[];
BEGIN
  IF v_clean_token = '' THEN
    RETURN;
  END IF;

  IF v_clean_device <> '' THEN
    v_device_hash := encode(extensions.digest('alamri_device_v1:' || v_clean_device, 'sha256'), 'hex');
  END IF;

  v_token_hash := encode(extensions.digest('alamri_sess_v1:' || v_clean_token, 'sha256'), 'hex');

  SELECT * INTO v_sess
  FROM public.mineral_access_sessions
  WHERE session_token_hash = v_token_hash
  LIMIT 1;

  IF NOT FOUND THEN
    RETURN;
  END IF;

  SELECT * INTO v_pk
  FROM public.mineral_passkeys
  WHERE id = v_sess.passkey_id;

  IF NOT FOUND THEN
    RETURN;
  END IF;

  -- Reject if bound session or passkey belongs to a different device/user
  IF v_sess.device_hash IS NOT NULL
     AND (v_device_hash IS NULL OR v_sess.device_hash <> v_device_hash) THEN
    RETURN;
  END IF;

  IF v_pk.claimed_device_hash IS NOT NULL
     AND (v_device_hash IS NULL OR v_pk.claimed_device_hash <> v_device_hash) THEN
    RETURN;
  END IF;

  IF v_pk.status = 'Active' AND v_pk.expires_at <= now() THEN
    UPDATE public.mineral_passkeys
    SET status = 'Expired'
    WHERE id = v_pk.id;
    v_pk.status := 'Expired';
  END IF;

  SELECT coalesce(array_agg(DISTINCT mk), ARRAY[]::text[])
  INTO v_minerals
  FROM public.mineral_location_access_requests r,
       unnest(
         CASE
           WHEN coalesce(array_length(r.requested_minerals, 1), 0) > 0 THEN r.requested_minerals
           ELSE ARRAY[r.mineral_key]
         END
       ) AS mk
  WHERE r.passkey_id = v_pk.id
    AND r.status = 'Approved';

  IF v_sess.revoked_at IS NOT NULL OR v_pk.status <> 'Active' OR v_sess.expires_at <= now() THEN
    RETURN QUERY SELECT
      v_sess.id,
      v_pk.id,
      v_sess.customer_email,
      v_sess.customer_name,
      v_pk.passkey_hint,
      CASE
        WHEN v_sess.revoked_at IS NOT NULL OR v_pk.status = 'Revoked' THEN 'Revoked'
        ELSE 'Expired'
      END,
      least(v_sess.expires_at, v_pk.expires_at),
      ARRAY[]::text[];
    RETURN;
  END IF;

  IF coalesce(array_length(v_minerals, 1), 0) = 0 THEN
    RETURN QUERY SELECT
      v_sess.id,
      v_pk.id,
      v_sess.customer_email,
      v_sess.customer_name,
      v_pk.passkey_hint,
      'Revoked'::text,
      least(v_sess.expires_at, v_pk.expires_at),
      ARRAY[]::text[];
    RETURN;
  END IF;

  UPDATE public.mineral_access_sessions
  SET last_accessed_at = now()
  WHERE id = v_sess.id;

  RETURN QUERY SELECT
    v_sess.id,
    v_pk.id,
    v_sess.customer_email,
    v_sess.customer_name,
    v_pk.passkey_hint,
    'Active'::text,
    least(v_sess.expires_at, v_pk.expires_at),
    v_minerals;
END;
$$;

REVOKE ALL ON FUNCTION public._resolve_active_mineral_session(text, text) FROM PUBLIC, anon, authenticated;

-- -----------------------------------------------------------------------------
-- 5. Update verify_guest_passkey to unlock ALL minerals in requested_minerals[]
-- -----------------------------------------------------------------------------
DROP FUNCTION IF EXISTS public.verify_guest_passkey(text, text, text);
CREATE OR REPLACE FUNCTION public.verify_guest_passkey(
  p_passkey text,
  p_mineral_key text DEFAULT NULL,
  p_device_id text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, extensions
AS $$
DECLARE
  v_normalized text := upper(trim(coalesce(p_passkey, '')));
  v_expected_mineral text := nullif(trim(coalesce(p_mineral_key, '')), '');
  v_device_clean text := trim(coalesce(p_device_id, ''));
  v_device_hash text;
  v_hash text;
  v_global_failures integer := 0;
  v_bucket_key text;
  v_bucket_failures integer := 0;
  v_pk public.mineral_passkeys%ROWTYPE;
  v_approved_minerals text[];
  v_customer_name text := '';
  v_claimed_at timestamptz;
  v_session_token text;
  v_session_hash text;
BEGIN
  IF v_normalized = '' THEN
    RETURN jsonb_build_object(
      'valid', false,
      'code', 'PASSKEY_REQUIRED',
      'message', 'Please enter your access passkey.'
    );
  END IF;

  IF length(v_device_clean) < 16 THEN
    RETURN jsonb_build_object(
      'valid', false,
      'code', 'DEVICE_ID_REQUIRED',
      'message', 'Unable to bind passkey to this device. Please enable browser storage or refresh and try again.'
    );
  END IF;

  v_device_hash := encode(extensions.digest('alamri_device_v1:' || v_device_clean, 'sha256'), 'hex');

  SELECT count(*)::integer INTO v_global_failures
  FROM public.passkey_verification_attempts
  WHERE succeeded = false
    AND attempted_at >= now() - interval '5 minutes';

  IF v_global_failures >= 25 THEN
    RETURN jsonb_build_object(
      'valid', false,
      'code', 'RATE_LIMITED',
      'message', 'Too many failed passkey verification attempts. Please try again in a few minutes.'
    );
  END IF;

  v_hash := encode(extensions.digest('alamri_mineral_pk_v1:' || v_normalized, 'sha256'), 'hex');
  v_bucket_key := 'PK:' || left(v_hash, 12);

  SELECT count(*)::integer INTO v_bucket_failures
  FROM public.passkey_verification_attempts
  WHERE bucket_key = v_bucket_key
    AND succeeded = false
    AND attempted_at >= now() - interval '15 minutes';

  IF v_bucket_failures >= 5 THEN
    RETURN jsonb_build_object(
      'valid', false,
      'code', 'RATE_LIMITED',
      'message', 'Too many failed verification attempts. Please wait 15 minutes before trying again.'
    );
  END IF;

  SELECT * INTO v_pk
  FROM public.mineral_passkeys
  WHERE passkey_hash = v_hash
  LIMIT 1;

  IF NOT FOUND THEN
    INSERT INTO public.passkey_verification_attempts (user_id, email, bucket_key, succeeded, failure_code)
    VALUES (NULL, '', v_bucket_key, false, 'INVALID_PASSKEY');

    INSERT INTO public.mineral_location_access_logs (
      request_id, user_id, user_name, user_email, mineral_key, location_key, action, actor_id, details
    )
    VALUES (
      NULL, NULL, 'Guest', '', coalesce(v_expected_mineral, 'SYSTEM'), 'PASSKEY',
      'PASSKEY_INVALID', NULL, jsonb_build_object('reason', 'hash_not_found')
    );

    RETURN jsonb_build_object(
      'valid', false,
      'code', 'INVALID_PASSKEY',
      'message', 'Invalid access passkey. Please verify the passkey from your approval email.'
    );
  END IF;

  IF v_pk.status = 'Revoked' THEN
    INSERT INTO public.passkey_verification_attempts (user_id, email, bucket_key, succeeded, failure_code)
    VALUES (NULL, coalesce(v_pk.customer_email, ''), v_bucket_key, false, 'REVOKED');

    RETURN jsonb_build_object(
      'valid', false,
      'code', 'REVOKED',
      'message', 'This access passkey has been revoked by an administrator.'
    );
  END IF;

  IF v_pk.status = 'Expired' OR v_pk.expires_at <= now() THEN
    IF v_pk.status = 'Active' THEN
      UPDATE public.mineral_passkeys SET status = 'Expired' WHERE id = v_pk.id;
    END IF;

    INSERT INTO public.passkey_verification_attempts (user_id, email, bucket_key, succeeded, failure_code)
    VALUES (NULL, coalesce(v_pk.customer_email, ''), v_bucket_key, false, 'EXPIRED');

    INSERT INTO public.mineral_location_access_logs (
      request_id, user_id, user_name, user_email, mineral_key, location_key, action, actor_id, details
    )
    VALUES (
      v_pk.location_request_id, NULL, 'Guest', coalesce(v_pk.customer_email, ''), coalesce(v_expected_mineral, 'SYSTEM'), 'PASSKEY',
      'PASSKEY_EXPIRED', NULL, jsonb_build_object('passkey_id', v_pk.id)
    );

    RETURN jsonb_build_object(
      'valid', false,
      'code', 'EXPIRED',
      'message', 'Your access passkey has expired. Please submit a new access request.'
    );
  END IF;

  SELECT
    coalesce(array_agg(DISTINCT mk), ARRAY[]::text[]),
    coalesce(max(r.user_name), '')
  INTO v_approved_minerals, v_customer_name
  FROM public.mineral_location_access_requests r,
       unnest(
         CASE
           WHEN coalesce(array_length(r.requested_minerals, 1), 0) > 0 THEN r.requested_minerals
           ELSE ARRAY[r.mineral_key]
         END
       ) AS mk
  WHERE r.passkey_id = v_pk.id
    AND r.status = 'Approved';

  IF coalesce(array_length(v_approved_minerals, 1), 0) = 0 THEN
    INSERT INTO public.passkey_verification_attempts (user_id, email, bucket_key, succeeded, failure_code)
    VALUES (NULL, coalesce(v_pk.customer_email, ''), v_bucket_key, false, 'NO_ACTIVE_APPROVAL');

    RETURN jsonb_build_object(
      'valid', false,
      'code', 'REVOKED',
      'message', 'No active approved access request matches this passkey.'
    );
  END IF;

  -- Enforce strict per-mineral scoping before device claim
  IF v_expected_mineral IS NOT NULL AND NOT (v_expected_mineral = ANY(v_approved_minerals)) THEN
    INSERT INTO public.mineral_location_access_logs (
      request_id, user_id, user_name, user_email, mineral_key, location_key, action, actor_id, details
    )
    VALUES (
      v_pk.location_request_id,
      NULL,
      coalesce(nullif(v_customer_name, ''), 'Guest'),
      coalesce(v_pk.customer_email, ''),
      v_expected_mineral,
      'PASSKEY',
      'ACCESS_DENIED',
      NULL,
      jsonb_build_object(
        'reason', 'wrong_mineral',
        'passkey_id', v_pk.id,
        'approved_minerals', to_jsonb(v_approved_minerals),
        'attempted_mineral', v_expected_mineral
      )
    );

    RETURN jsonb_build_object(
      'valid', false,
      'code', 'WRONG_MINERAL',
      'message', format(
        'This passkey is only authorized for %s, not %s.',
        array_to_string(v_approved_minerals, ', '),
        v_expected_mineral
      ),
      'passkey_hint', v_pk.passkey_hint,
      'mineral_keys', to_jsonb(v_approved_minerals)
    );
  END IF;

  -- Enforce single-user / single-device binding atomically
  UPDATE public.mineral_passkeys
  SET claimed_device_hash = coalesce(claimed_device_hash, v_device_hash),
      claimed_at = coalesce(claimed_at, now()),
      activated_at = coalesce(activated_at, now()),
      last_used_at = now(),
      use_count = use_count + 1
  WHERE id = v_pk.id
    AND (claimed_device_hash IS NULL OR claimed_device_hash = v_device_hash)
  RETURNING claimed_at INTO v_claimed_at;

  IF NOT FOUND THEN
    INSERT INTO public.passkey_verification_attempts (
      user_id, email, bucket_key, succeeded, failure_code
    )
    VALUES (NULL, coalesce(v_pk.customer_email, ''), v_bucket_key, false, 'ALREADY_CLAIMED');

    INSERT INTO public.mineral_location_access_logs (
      request_id, user_id, user_name, user_email, mineral_key, location_key, action, actor_id, details
    )
    VALUES (
      v_pk.location_request_id,
      NULL,
      coalesce(nullif(v_customer_name, ''), 'Guest'),
      coalesce(v_pk.customer_email, ''),
      coalesce(v_expected_mineral, v_pk.mineral_key, 'MULTI'),
      'PASSKEY',
      'PASSKEY_REUSE_BLOCKED',
      NULL,
      jsonb_build_object(
        'reason', 'passkey_already_claimed_by_another_user',
        'passkey_id', v_pk.id,
        'passkey_hint', v_pk.passkey_hint,
        'claimed_at', v_pk.claimed_at
      )
    );

    RETURN jsonb_build_object(
      'valid', false,
      'code', 'ALREADY_CLAIMED',
      'message', 'This passkey is already bound to another user/device and cannot be used by multiple users. Please submit a new access request for your own passkey.'
    );
  END IF;

  UPDATE public.mineral_location_access_requests
  SET passkey_verified_at = coalesce(passkey_verified_at, now())
  WHERE passkey_id = v_pk.id
    AND status = 'Approved';

  UPDATE public.mineral_access_sessions
  SET revoked_at = now()
  WHERE passkey_id = v_pk.id
    AND revoked_at IS NULL;

  v_session_token := encode(extensions.gen_random_bytes(32), 'hex');
  v_session_hash := encode(extensions.digest('alamri_sess_v1:' || v_session_token, 'sha256'), 'hex');

  INSERT INTO public.mineral_access_sessions (
    session_token_hash,
    passkey_id,
    device_hash,
    customer_email,
    customer_name,
    mineral_keys,
    expires_at,
    last_accessed_at
  )
  VALUES (
    v_session_hash,
    v_pk.id,
    v_device_hash,
    coalesce(v_pk.customer_email, ''),
    coalesce(nullif(v_customer_name, ''), v_pk.customer_email, 'Customer'),
    v_approved_minerals,
    v_pk.expires_at,
    now()
  );

  INSERT INTO public.passkey_verification_attempts (user_id, email, bucket_key, succeeded)
  VALUES (NULL, coalesce(v_pk.customer_email, ''), v_bucket_key, true);

  INSERT INTO public.mineral_location_access_logs (
    request_id, user_id, user_name, user_email, mineral_key, location_key, action, actor_id, details
  )
  VALUES (
    v_pk.location_request_id,
    NULL,
    coalesce(nullif(v_customer_name, ''), 'Customer'),
    coalesce(v_pk.customer_email, ''),
    CASE
      WHEN array_length(v_approved_minerals, 1) = 1 THEN v_approved_minerals[1]
      ELSE array_to_string(v_approved_minerals, ', ')
    END,
    'PASSKEY_VERIFIED',
    'PASSKEY_VERIFIED',
    NULL,
    jsonb_build_object(
      'passkey_id', v_pk.id,
      'unlocked_minerals', to_jsonb(v_approved_minerals),
      'device_bound', true
    )
  );

  RETURN jsonb_build_object(
    'valid', true,
    'code', 'AUTHORIZED',
    'message', 'Passkey verified! All approved minerals for your request are now unlocked on this device.',
    'session_token', v_session_token,
    'passkey_hint', v_pk.passkey_hint,
    'customer_name', v_customer_name,
    'customer_email', v_pk.customer_email,
    'mineral_keys', to_jsonb(v_approved_minerals),
    'expires_at', v_pk.expires_at
  );
END;
$$;

REVOKE ALL ON FUNCTION public.verify_guest_passkey(text, text, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.verify_guest_passkey(text, text, text) TO anon, authenticated, service_role;

-- -----------------------------------------------------------------------------
-- 6. Update admin_delete_location_access_request for requested_minerals[]
-- -----------------------------------------------------------------------------
DROP FUNCTION IF EXISTS public.admin_delete_location_access_request(uuid);
CREATE OR REPLACE FUNCTION public.admin_delete_location_access_request(
  p_request_id uuid
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_req record;
  v_minerals text[];
  v_remaining_minerals text[];
  v_mk text;
BEGIN
  IF NOT public.is_admin() THEN
    RAISE EXCEPTION 'Unauthorized: Administrator privileges required';
  END IF;

  SELECT
    r.id,
    r.user_id,
    r.user_name,
    r.user_email,
    r.mineral_key,
    r.requested_minerals,
    r.location_key,
    r.location_name,
    r.status,
    r.passkey_id
  INTO v_req
  FROM public.mineral_location_access_requests r
  WHERE r.id = p_request_id;

  IF NOT FOUND THEN
    RETURN jsonb_build_object(
      'success', false,
      'message', 'Access request not found or already deleted.'
    );
  END IF;

  v_minerals := CASE
    WHEN coalesce(array_length(v_req.requested_minerals, 1), 0) > 0 THEN v_req.requested_minerals
    ELSE ARRAY[v_req.mineral_key]
  END;

  INSERT INTO public.mineral_location_access_logs (
    request_id,
    user_id,
    user_name,
    user_email,
    mineral_key,
    location_key,
    action,
    actor_id,
    details
  )
  VALUES (
    v_req.id,
    v_req.user_id,
    coalesce(nullif(v_req.user_name, ''), 'Guest'),
    coalesce(v_req.user_email, ''),
    CASE WHEN array_length(v_minerals, 1) = 1 THEN v_minerals[1] ELSE array_to_string(v_minerals, ', ') END,
    v_req.location_key,
    'REQUEST_DELETED',
    auth.uid(),
    jsonb_build_object(
      'deleted_request_id', v_req.id,
      'previous_status', v_req.status,
      'location_name', v_req.location_name,
      'requested_minerals', to_jsonb(v_minerals),
      'passkey_id', v_req.passkey_id
    )
  );

  DELETE FROM public.mineral_location_access_requests
  WHERE id = p_request_id;

  IF v_req.passkey_id IS NOT NULL THEN
    SELECT coalesce(array_agg(DISTINCT mk), ARRAY[]::text[])
    INTO v_remaining_minerals
    FROM public.mineral_location_access_requests r2,
         unnest(
           CASE
             WHEN coalesce(array_length(r2.requested_minerals, 1), 0) > 0 THEN r2.requested_minerals
             ELSE ARRAY[r2.mineral_key]
           END
         ) AS mk
    WHERE r2.passkey_id = v_req.passkey_id
      AND r2.status = 'Approved';

    IF coalesce(array_length(v_remaining_minerals, 1), 0) = 0 THEN
      UPDATE public.mineral_passkeys
      SET
        status = 'Revoked',
        revoked_at = coalesce(revoked_at, now()),
        revoked_by = coalesce(revoked_by, auth.uid()),
        revoke_reason = coalesce(
          nullif(revoke_reason, ''),
          'Linked access request deleted by administrator'
        )
      WHERE id = v_req.passkey_id
        AND status = 'Active';

      UPDATE public.mineral_access_sessions
      SET revoked_at = now()
      WHERE passkey_id = v_req.passkey_id
        AND revoked_at IS NULL;
    ELSE
      FOREACH v_mk IN ARRAY v_minerals LOOP
        IF NOT (v_mk = ANY(v_remaining_minerals)) THEN
          DELETE FROM public.mineral_passkey_minerals
          WHERE passkey_id = v_req.passkey_id
            AND lower(mineral_key) = lower(v_mk);

          UPDATE public.mineral_access_sessions
          SET mineral_keys = array_remove(mineral_keys, v_mk)
          WHERE passkey_id = v_req.passkey_id
            AND revoked_at IS NULL;
        END IF;
      END LOOP;
    END IF;
  END IF;

  RETURN jsonb_build_object(
    'success', true,
    'message', 'Access request deleted.',
    'deleted_id', p_request_id
  );
END;
$$;

REVOKE ALL ON FUNCTION public.admin_delete_location_access_request(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_delete_location_access_request(uuid) TO authenticated, service_role;
