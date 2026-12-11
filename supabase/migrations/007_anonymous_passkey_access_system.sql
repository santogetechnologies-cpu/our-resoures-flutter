-- =============================================================================
-- Migration 007: No-Login Email-Based Passkey Access System for 11 Minerals
-- =============================================================================
-- Completely removes customer login/account requirements while preserving
-- Admin authentication (`public.admin_users` / `public.is_admin()`).
-- Customers submit requests using ONLY Full Name, Phone Number, and Email.
-- Admin manually approves/rejects; backend issues hashed passkey + Resend email.
-- Customer enters passkey -> verified via hash -> creates short-lived/expiring
-- server-side `mineral_access_sessions` token -> unlocks 11 Minerals & exact
-- Latitude / Longitude exclusively through SECURITY DEFINER authorization.
-- =============================================================================

CREATE EXTENSION IF NOT EXISTS pgcrypto;

-- -----------------------------------------------------------------------------
-- 1. Drop Customer Account Auto-Sync Trigger on auth.users
-- -----------------------------------------------------------------------------
DROP TRIGGER IF EXISTS trg_sync_customer_profile_on_auth_insert ON auth.users;

-- -----------------------------------------------------------------------------
-- 2. Allow Guest (No-Account) Rows in mineral_location_access_requests
-- -----------------------------------------------------------------------------
ALTER TABLE public.mineral_location_access_requests
  ALTER COLUMN user_id DROP NOT NULL;

ALTER TABLE public.mineral_location_access_requests
  ADD COLUMN IF NOT EXISTS customer_email_normalized text
    GENERATED ALWAYS AS (lower(trim(user_email))) STORED;

CREATE INDEX IF NOT EXISTS idx_loc_access_guest_email_mineral
  ON public.mineral_location_access_requests (
    customer_email_normalized,
    mineral_key,
    status,
    requested_at DESC
  );

-- Maintain normalized_email on mineral_passkeys safely
CREATE INDEX IF NOT EXISTS idx_mineral_passkeys_hash_status
  ON public.mineral_passkeys (passkey_hash, status, expires_at DESC);

-- -----------------------------------------------------------------------------
-- 3. Server-Side Access Sessions Table (No Passkeys Stored in Client/Browser)
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.mineral_access_sessions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  session_token_hash text NOT NULL UNIQUE,
  passkey_id uuid NOT NULL REFERENCES public.mineral_passkeys(id) ON DELETE CASCADE,
  customer_email text NOT NULL DEFAULT '',
  customer_name text NOT NULL DEFAULT '',
  mineral_keys text[] NOT NULL DEFAULT ARRAY[]::text[],
  expires_at timestamptz NOT NULL,
  revoked_at timestamptz NULL,
  last_accessed_at timestamptz NULL,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_mineral_access_sessions_token_hash
  ON public.mineral_access_sessions (session_token_hash, expires_at DESC);

CREATE INDEX IF NOT EXISTS idx_mineral_access_sessions_passkey_id
  ON public.mineral_access_sessions (passkey_id);

ALTER TABLE public.mineral_access_sessions ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON TABLE public.mineral_access_sessions FROM PUBLIC, anon, authenticated;
GRANT ALL ON TABLE public.mineral_access_sessions TO service_role;

DROP POLICY IF EXISTS "Only admins can read mineral_access_sessions"
  ON public.mineral_access_sessions;
CREATE POLICY "Only admins can read mineral_access_sessions"
  ON public.mineral_access_sessions
  FOR SELECT
  TO authenticated
  USING (public.is_admin());

-- Ensure passkey_verification_attempts tracks anonymous verification buckets
ALTER TABLE public.passkey_verification_attempts
  ADD COLUMN IF NOT EXISTS bucket_key text NOT NULL DEFAULT 'ANON';

CREATE INDEX IF NOT EXISTS idx_passkey_attempts_bucket_time
  ON public.passkey_verification_attempts (bucket_key, attempted_at DESC);

-- -----------------------------------------------------------------------------
-- 4. Lock Down Direct Table Reads via RLS (Admins Only; Customers Use RPCs)
-- -----------------------------------------------------------------------------
DROP POLICY IF EXISTS "Only approved users or admins can read exact coordinates"
  ON public.restricted_mineral_exact_coordinates;
DROP POLICY IF EXISTS "Only admins can read exact coordinates directly"
  ON public.restricted_mineral_exact_coordinates;
CREATE POLICY "Only admins can read exact coordinates directly"
  ON public.restricted_mineral_exact_coordinates
  FOR SELECT
  TO authenticated
  USING (public.is_admin());

DROP POLICY IF EXISTS "Users read own location requests and admins read all"
  ON public.mineral_location_access_requests;
DROP POLICY IF EXISTS "Only admins can read mineral_location_access_requests"
  ON public.mineral_location_access_requests;
CREATE POLICY "Only admins can read mineral_location_access_requests"
  ON public.mineral_location_access_requests
  FOR SELECT
  TO authenticated
  USING (public.is_admin());

-- -----------------------------------------------------------------------------
-- 5. Internal Helper: Resolve Active Session -> Approved Minerals & Passkey
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public._resolve_active_mineral_session(
  p_session_token text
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
  v_token_hash text;
  v_sess public.mineral_access_sessions%ROWTYPE;
  v_pk public.mineral_passkeys%ROWTYPE;
  v_minerals text[];
BEGIN
  IF v_clean_token = '' THEN
    RETURN;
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

  -- Mark expired passkey consistently
  IF v_pk.status = 'Active' AND v_pk.expires_at <= now() THEN
    UPDATE public.mineral_passkeys
    SET status = 'Expired'
    WHERE id = v_pk.id;
    v_pk.status := 'Expired';
  END IF;

  SELECT coalesce(array_agg(DISTINCT r.mineral_key), ARRAY[]::text[])
  INTO v_minerals
  FROM public.mineral_location_access_requests r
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

REVOKE ALL ON FUNCTION public._resolve_active_mineral_session(text) FROM PUBLIC, anon, authenticated;

-- -----------------------------------------------------------------------------
-- 6. Submit No-Login Guest Mineral Access Request (Name + Phone + Email)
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
  v_keys text[];
  v_mineral text;
  v_primary_loc public.restricted_mineral_locations%ROWTYPE;
  v_target_loc public.restricted_mineral_locations%ROWTYPE;
  v_existing public.mineral_location_access_requests%ROWTYPE;
  v_created public.mineral_location_access_requests%ROWTYPE;
  v_created_ids uuid[] := ARRAY[]::uuid[];
  v_created_minerals text[] := ARRAY[]::text[];
  v_skipped_minerals text[] := ARRAY[]::text[];
  v_first_id uuid;
  v_notes text := nullif(trim(coalesce(p_notes, '')), '');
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

  IF p_mineral_keys IS NULL OR coalesce(array_length(p_mineral_keys, 1), 0) = 0 THEN
    SELECT array_agg(mineral_key ORDER BY sort_order)
    INTO v_keys
    FROM public.minerals
    WHERE is_restricted = true;
  ELSE
    SELECT array_agg(DISTINCT trim(k))
    INTO v_keys
    FROM unnest(p_mineral_keys) AS k
    WHERE trim(k) <> '';
  END IF;

  IF coalesce(array_length(v_keys, 1), 0) = 0 THEN
    RETURN jsonb_build_object(
      'success', false,
      'code', 'INVALID_SELECTION',
      'message', 'Please select at least one restricted mineral.'
    );
  END IF;

  IF trim(coalesce(p_primary_location_key, '')) <> '' THEN
    SELECT * INTO v_primary_loc
    FROM public.restricted_mineral_locations
    WHERE location_key = trim(coalesce(p_primary_location_key, ''));
  END IF;

  FOREACH v_mineral IN ARRAY v_keys LOOP
    -- Check duplicate Pending request for the same email + mineral
    SELECT * INTO v_existing
    FROM public.mineral_location_access_requests
    WHERE customer_email_normalized = v_email
      AND mineral_key = v_mineral
      AND status = 'Pending'
    ORDER BY requested_at DESC
    LIMIT 1;

    IF FOUND THEN
      v_skipped_minerals := array_append(v_skipped_minerals, v_mineral);
      CONTINUE;
    END IF;

    IF v_primary_loc.location_key IS NOT NULL AND v_primary_loc.mineral_key = v_mineral THEN
      v_target_loc := v_primary_loc;
    ELSE
      SELECT * INTO v_target_loc
      FROM public.restricted_mineral_locations
      WHERE mineral_key = v_mineral
      ORDER BY sort_index ASC
      LIMIT 1;
    END IF;

    IF v_target_loc.location_key IS NULL THEN
      CONTINUE;
    END IF;

    INSERT INTO public.mineral_location_access_requests (
      user_id,
      user_name,
      user_email,
      mobile_number,
      mineral_key,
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
      v_target_loc.location_key,
      v_target_loc.location_name,
      v_target_loc.region,
      coalesce(v_notes, '11 Minerals Access Request'),
      'Pending'
    )
    RETURNING * INTO v_created;

    IF v_first_id IS NULL THEN
      v_first_id := v_created.id;
    END IF;

    v_created_ids := array_append(v_created_ids, v_created.id);
    v_created_minerals := array_append(v_created_minerals, v_created.mineral_key);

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
      v_created.mineral_key,
      v_created.location_key,
      'REQUEST_SUBMITTED',
      NULL,
      jsonb_build_object(
        'mobile_number', v_phone,
        'location_name', v_target_loc.location_name,
        'region', v_target_loc.region,
        'guest_request', true
      )
    );
  END LOOP;

  IF coalesce(array_length(v_created_ids, 1), 0) = 0 THEN
    RETURN jsonb_build_object(
      'success', false,
      'code', 'DUPLICATE_PENDING',
      'status', 'Pending',
      'message', 'A pending access request already exists for this email address and selected mineral(s). Please wait for administrator approval.'
    );
  END IF;

  RETURN jsonb_build_object(
    'success', true,
    'code', 'REQUEST_SUBMITTED',
    'status', 'Pending',
    'request_id', v_first_id,
    'created_request_ids', to_jsonb(v_created_ids),
    'created_minerals', to_jsonb(v_created_minerals),
    'skipped_minerals', to_jsonb(v_skipped_minerals),
    'message', 'Your access request has been submitted successfully. You will receive an email after administrator approval.'
  );
END;
$$;

REVOKE ALL ON FUNCTION public.submit_guest_mineral_access_request(text, text, text, text[], text, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.submit_guest_mineral_access_request(text, text, text, text[], text, text)
  TO anon, authenticated, service_role;

-- -----------------------------------------------------------------------------
-- 7. Verify Guest Passkey (No Customer Login) -> Issue Opaque Session Token
-- -----------------------------------------------------------------------------
DROP FUNCTION IF EXISTS public.verify_guest_passkey(text);
CREATE OR REPLACE FUNCTION public.verify_guest_passkey(
  p_passkey text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, extensions
AS $$
DECLARE
  v_normalized text := upper(trim(coalesce(p_passkey, '')));
  v_hash text;
  v_global_failures integer := 0;
  v_bucket_key text;
  v_bucket_failures integer := 0;
  v_pk public.mineral_passkeys%ROWTYPE;
  v_approved_minerals text[];
  v_customer_name text := '';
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

  -- Global brute-force throttle + per-code-prefix throttle (15 min window)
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
      NULL, NULL, 'Guest', '', 'SYSTEM', 'PASSKEY',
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
      v_pk.location_request_id, NULL, 'Guest', coalesce(v_pk.customer_email, ''), 'SYSTEM', 'PASSKEY',
      'PASSKEY_EXPIRED', NULL, jsonb_build_object('passkey_id', v_pk.id)
    );

    RETURN jsonb_build_object(
      'valid', false,
      'code', 'EXPIRED',
      'message', 'Your access passkey has expired. Please submit a new access request.'
    );
  END IF;

  -- Check currently approved requests tied to this passkey
  SELECT
    coalesce(array_agg(DISTINCT r.mineral_key), ARRAY[]::text[]),
    coalesce(max(r.user_name), '')
  INTO v_approved_minerals, v_customer_name
  FROM public.mineral_location_access_requests r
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

  -- Mark passkey used & verified
  UPDATE public.mineral_passkeys
  SET activated_at = coalesce(activated_at, now()),
      last_used_at = now(),
      use_count = use_count + 1
  WHERE id = v_pk.id;

  UPDATE public.mineral_location_access_requests
  SET passkey_verified_at = coalesce(passkey_verified_at, now())
  WHERE passkey_id = v_pk.id
    AND status = 'Approved';

  -- Issue opaque random session token (store ONLY SHA-256 hash in DB)
  v_session_token := encode(extensions.gen_random_bytes(32), 'hex');
  v_session_hash := encode(extensions.digest('alamri_sess_v1:' || v_session_token, 'sha256'), 'hex');

  INSERT INTO public.mineral_access_sessions (
    session_token_hash,
    passkey_id,
    customer_email,
    customer_name,
    mineral_keys,
    expires_at,
    last_accessed_at
  )
  VALUES (
    v_session_hash,
    v_pk.id,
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
    coalesce(v_pk.mineral_key, 'MULTI'),
    'PASSKEY_VERIFIED',
    'PASSKEY_VERIFIED',
    NULL,
    jsonb_build_object(
      'passkey_id', v_pk.id,
      'unlocked_minerals', to_jsonb(v_approved_minerals)
    )
  );

  RETURN jsonb_build_object(
    'valid', true,
    'code', 'AUTHORIZED',
    'message', 'Passkey verified! Authorized 11 Minerals coordinates are now unlocked.',
    'session_token', v_session_token,
    'passkey_hint', v_pk.passkey_hint,
    'customer_name', v_customer_name,
    'customer_email', v_pk.customer_email,
    'mineral_keys', to_jsonb(v_approved_minerals),
    'expires_at', v_pk.expires_at
  );
END;
$$;

REVOKE ALL ON FUNCTION public.verify_guest_passkey(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.verify_guest_passkey(text) TO anon, authenticated, service_role;

-- -----------------------------------------------------------------------------
-- 8. Mineral Access Gate (No Customer Login; Checks Admin OR Valid Session)
-- -----------------------------------------------------------------------------
DROP FUNCTION IF EXISTS public.get_mineral_access_gate(text);
DROP FUNCTION IF EXISTS public.get_mineral_access_gate(text, text);
CREATE OR REPLACE FUNCTION public.get_mineral_access_gate(
  p_mineral_key text,
  p_session_token text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, extensions
AS $$
DECLARE
  v_mineral_key text := trim(coalesce(p_mineral_key, ''));
  v_is_restricted boolean := false;
  v_default_loc public.restricted_mineral_locations%ROWTYPE;
  v_sess record;
BEGIN
  SELECT is_restricted INTO v_is_restricted
  FROM public.minerals
  WHERE mineral_key = v_mineral_key;

  IF NOT coalesce(v_is_restricted, false) THEN
    RETURN jsonb_build_object(
      'authorized', true,
      'status', 'Unrestricted',
      'mineral_key', v_mineral_key
    );
  END IF;

  SELECT * INTO v_default_loc
  FROM public.restricted_mineral_locations
  WHERE mineral_key = v_mineral_key
  ORDER BY sort_index ASC
  LIMIT 1;

  IF public.is_admin() THEN
    RETURN jsonb_build_object(
      'authorized', true,
      'status', 'Approved',
      'mineral_key', v_mineral_key,
      'admin_response', 'Administrator full access',
      'default_location_key', v_default_loc.location_key,
      'default_location_name', v_default_loc.location_name,
      'default_region', v_default_loc.region
    );
  END IF;

  IF trim(coalesce(p_session_token, '')) <> '' THEN
    SELECT * INTO v_sess
    FROM public._resolve_active_mineral_session(p_session_token)
    LIMIT 1;

    IF FOUND THEN
      IF v_sess.passkey_status = 'Revoked' THEN
        RETURN jsonb_build_object(
          'authorized', false,
          'status', 'Revoked',
          'mineral_key', v_mineral_key,
          'passkey_required', true,
          'passkey_hint', v_sess.passkey_hint,
          'default_location_key', v_default_loc.location_key,
          'default_location_name', v_default_loc.location_name,
          'default_region', v_default_loc.region
        );
      ELSIF v_sess.passkey_status = 'Expired' THEN
        RETURN jsonb_build_object(
          'authorized', false,
          'status', 'PasskeyExpired',
          'mineral_key', v_mineral_key,
          'passkey_required', true,
          'passkey_hint', v_sess.passkey_hint,
          'passkey_expires_at', v_sess.expires_at,
          'default_location_key', v_default_loc.location_key,
          'default_location_name', v_default_loc.location_name,
          'default_region', v_default_loc.region
        );
      ELSIF v_mineral_key = ANY(v_sess.approved_minerals) THEN
        RETURN jsonb_build_object(
          'authorized', true,
          'status', 'Approved',
          'mineral_key', v_mineral_key,
          'passkey_required', false,
          'passkey_hint', v_sess.passkey_hint,
          'passkey_expires_at', v_sess.expires_at,
          'default_location_key', v_default_loc.location_key,
          'default_location_name', v_default_loc.location_name,
          'default_region', v_default_loc.region
        );
      END IF;
    END IF;
  END IF;

  RETURN jsonb_build_object(
    'authorized', false,
    'status', 'PasskeyRequired',
    'mineral_key', v_mineral_key,
    'passkey_required', true,
    'default_location_key', v_default_loc.location_key,
    'default_location_name', v_default_loc.location_name,
    'default_region', v_default_loc.region
  );
END;
$$;

REVOKE ALL ON FUNCTION public.get_mineral_access_gate(text, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_mineral_access_gate(text, text) TO anon, authenticated, service_role;

-- -----------------------------------------------------------------------------
-- 9. Exact Coordinates RPC (Checks Admin OR Verified Active Session Token)
-- -----------------------------------------------------------------------------
DROP FUNCTION IF EXISTS public.get_location_access_and_coordinates(text);
DROP FUNCTION IF EXISTS public.get_location_access_and_coordinates(text, text);
CREATE OR REPLACE FUNCTION public.get_location_access_and_coordinates(
  p_location_key text,
  p_session_token text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, extensions
AS $$
DECLARE
  v_loc public.restricted_mineral_locations%ROWTYPE;
  v_coords public.restricted_mineral_exact_coordinates%ROWTYPE;
  v_sess record;
BEGIN
  SELECT * INTO v_loc
  FROM public.restricted_mineral_locations
  WHERE location_key = trim(coalesce(p_location_key, ''));

  IF NOT FOUND THEN
    RETURN jsonb_build_object(
      'authorized', false,
      'status', 'INVALID_LOCATION'
    );
  END IF;

  IF public.is_admin() THEN
    SELECT * INTO v_coords
    FROM public.restricted_mineral_exact_coordinates
    WHERE location_key = v_loc.location_key;

    RETURN jsonb_build_object(
      'authorized', true,
      'status', 'Approved',
      'location_key', v_loc.location_key,
      'admin_response', 'Administrator full access',
      'exact_latitude', v_coords.exact_latitude,
      'exact_longitude', v_coords.exact_longitude
    );
  END IF;

  IF trim(coalesce(p_session_token, '')) <> '' THEN
    SELECT * INTO v_sess
    FROM public._resolve_active_mineral_session(p_session_token)
    LIMIT 1;

    IF FOUND THEN
      IF v_sess.passkey_status = 'Revoked' THEN
        RETURN jsonb_build_object(
          'authorized', false,
          'status', 'Revoked',
          'location_key', v_loc.location_key,
          'passkey_required', true,
          'passkey_hint', v_sess.passkey_hint
        );
      ELSIF v_sess.passkey_status = 'Expired' THEN
        RETURN jsonb_build_object(
          'authorized', false,
          'status', 'PasskeyExpired',
          'location_key', v_loc.location_key,
          'passkey_required', true,
          'passkey_hint', v_sess.passkey_hint,
          'passkey_expires_at', v_sess.expires_at
        );
      ELSIF v_loc.mineral_key = ANY(v_sess.approved_minerals) THEN
        SELECT * INTO v_coords
        FROM public.restricted_mineral_exact_coordinates
        WHERE location_key = v_loc.location_key;

        INSERT INTO public.mineral_location_access_logs (
          request_id, user_id, user_name, user_email, mineral_key, location_key, action, actor_id, details
        )
        VALUES (
          NULL,
          NULL,
          coalesce(nullif(v_sess.customer_name, ''), 'Customer'),
          coalesce(v_sess.customer_email, ''),
          v_loc.mineral_key,
          v_loc.location_key,
          'COORDINATES_ACCESSED',
          NULL,
          jsonb_build_object('passkey_id', v_sess.passkey_id, 'session_id', v_sess.session_id)
        );

        RETURN jsonb_build_object(
          'authorized', true,
          'status', 'Approved',
          'location_key', v_loc.location_key,
          'passkey_hint', v_sess.passkey_hint,
          'passkey_expires_at', v_sess.expires_at,
          'exact_latitude', v_coords.exact_latitude,
          'exact_longitude', v_coords.exact_longitude
        );
      END IF;
    END IF;
  END IF;

  RETURN jsonb_build_object(
    'authorized', false,
    'status', 'PasskeyRequired',
    'location_key', v_loc.location_key,
    'passkey_required', true
  );
END;
$$;

REVOKE ALL ON FUNCTION public.get_location_access_and_coordinates(text, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_location_access_and_coordinates(text, text)
  TO anon, authenticated, service_role;

-- -----------------------------------------------------------------------------
-- 10. Cascade Session Revocation in Admin Review & Revoke RPCs
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.admin_revoke_passkey(
  p_passkey_id uuid,
  p_reason text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_pk public.mineral_passkeys%ROWTYPE;
BEGIN
  IF NOT public.is_admin() THEN
    RAISE EXCEPTION 'Unauthorized: Administrator privileges required';
  END IF;

  UPDATE public.mineral_passkeys
  SET status = 'Revoked',
      revoked_at = now(),
      revoked_by = auth.uid(),
      revoke_reason = coalesce(nullif(trim(p_reason), ''), 'Revoked by administrator')
  WHERE id = p_passkey_id
    AND status = 'Active'
  RETURNING * INTO v_pk;

  IF NOT FOUND THEN
    RETURN jsonb_build_object(
      'success', false,
      'message', 'Active passkey not found or already revoked.'
    );
  END IF;

  UPDATE public.mineral_access_sessions
  SET revoked_at = now()
  WHERE passkey_id = p_passkey_id
    AND revoked_at IS NULL;

  RETURN jsonb_build_object(
    'success', true,
    'passkey_id', v_pk.id,
    'status', v_pk.status,
    'revoked_at', v_pk.revoked_at
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.admin_review_location_access_request(
  p_request_id uuid,
  p_action text,
  p_admin_response text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_req public.mineral_location_access_requests%ROWTYPE;
  v_new_status text;
  v_log_action text;
BEGIN
  IF NOT public.is_admin() THEN
    RAISE EXCEPTION 'Unauthorized: Administrator privileges required';
  END IF;

  IF p_action NOT IN ('Approve', 'Reject', 'Revoke') THEN
    RETURN jsonb_build_object(
      'success', false,
      'message', 'Invalid action. Must be Approve, Reject, or Revoke.'
    );
  END IF;

  SELECT * INTO v_req
  FROM public.mineral_location_access_requests
  WHERE id = p_request_id;

  IF NOT FOUND THEN
    RETURN jsonb_build_object(
      'success', false,
      'message', 'Location access request not found.'
    );
  END IF;

  IF v_req.user_id IS NOT NULL AND v_req.user_id = auth.uid() THEN
    RETURN jsonb_build_object(
      'success', false,
      'message', 'Admins cannot approve, reject, or revoke their own requests.'
    );
  END IF;

  IF p_action = 'Approve' THEN
    v_new_status := 'Approved';
    v_log_action := 'APPROVED';
  ELSIF p_action = 'Revoke' THEN
    v_new_status := 'Revoked';
    v_log_action := 'REVOKED';
  ELSE
    v_new_status := 'Rejected';
    v_log_action := 'REJECTED';
  END IF;

  UPDATE public.mineral_location_access_requests
  SET status = v_new_status,
      reviewed_at = now(),
      reviewed_by = auth.uid(),
      admin_response = nullif(trim(coalesce(p_admin_response, '')), '')
  WHERE id = p_request_id
  RETURNING * INTO v_req;

  IF v_new_status IN ('Rejected', 'Revoked') AND v_req.passkey_id IS NOT NULL THEN
    UPDATE public.mineral_passkeys
    SET status = 'Revoked',
        revoked_at = now(),
        revoked_by = auth.uid(),
        revoke_reason = coalesce(v_req.admin_response, 'Revoked by administrator')
    WHERE id = v_req.passkey_id
      AND status = 'Active';

    UPDATE public.mineral_access_sessions
    SET revoked_at = now()
    WHERE passkey_id = v_req.passkey_id
      AND revoked_at IS NULL;
  END IF;

  INSERT INTO public.mineral_location_access_logs (
    request_id, user_id, user_name, user_email, mineral_key, location_key, action, actor_id, details
  )
  VALUES (
    v_req.id, v_req.user_id, v_req.user_name, v_req.user_email, v_req.mineral_key, v_req.location_key,
    v_log_action, auth.uid(), jsonb_build_object('admin_response', v_req.admin_response)
  );

  RETURN jsonb_build_object(
    'success', true,
    'request_id', v_req.id,
    'status', v_req.status,
    'reviewed_at', v_req.reviewed_at
  );
END;
$$;
