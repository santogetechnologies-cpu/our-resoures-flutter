-- =============================================================================
-- Migration 010: Single-User Passkey Binding
--
-- Ensures each issued passkey (and any opaque session tokens derived from it)
-- can ONLY be activated and used by ONE user/browser device:
--   1. Adds `claimed_device_hash` & `claimed_at` to `public.mineral_passkeys`
--      and `device_hash` to `public.mineral_access_sessions`.
--   2. Requires `p_device_id` on `verify_guest_passkey(text, text, text)`.
--      First valid activation atomically binds `claimed_device_hash`; any
--      subsequent verification attempt from a different device/browser is
--      blocked (`ALREADY_CLAIMED`) and logged as `PASSKEY_REUSE_BLOCKED`.
--   3. Revokes any prior session rows when issuing a fresh session for the
--      bound device, keeping strictly one active session per passkey.
--   4. `_resolve_active_mineral_session`, `get_mineral_access_gate`, and
--      `get_location_access_and_coordinates` verify `p_device_id` against both
--      the session's `device_hash` and the passkey's `claimed_device_hash` so
--      even copied session tokens cannot be shared across users.
-- =============================================================================

ALTER TABLE public.mineral_passkeys
  ADD COLUMN IF NOT EXISTS claimed_device_hash text NULL,
  ADD COLUMN IF NOT EXISTS claimed_at timestamptz NULL;

CREATE INDEX IF NOT EXISTS idx_mineral_passkeys_claimed_device
  ON public.mineral_passkeys (claimed_device_hash)
  WHERE claimed_device_hash IS NOT NULL;

ALTER TABLE public.mineral_access_sessions
  ADD COLUMN IF NOT EXISTS device_hash text NULL;

-- Extend audit log action CHECK constraint to include PASSKEY_REUSE_BLOCKED
ALTER TABLE public.mineral_location_access_logs
  DROP CONSTRAINT IF EXISTS mineral_location_access_logs_action_check;

ALTER TABLE public.mineral_location_access_logs
  ADD CONSTRAINT mineral_location_access_logs_action_check
  CHECK (
    action IN (
      'REQUEST_SUBMITTED',
      'APPROVED',
      'REJECTED',
      'REVOKED',
      'REQUEST_DELETED',
      'COORDINATES_ACCESSED',
      'ACCESS_DENIED',
      'PASSKEY_GENERATED',
      'PASSKEY_VERIFIED',
      'PASSKEY_INVALID',
      'PASSKEY_EXPIRED',
      'PASSKEY_REUSE_BLOCKED',
      'RATE_LIMITED'
    )
  );

-- -----------------------------------------------------------------------------
-- Internal Helper: Resolve Active Session -> Strict Single-User Device Binding
-- -----------------------------------------------------------------------------
DROP FUNCTION IF EXISTS public._resolve_active_mineral_session(text);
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

REVOKE ALL ON FUNCTION public._resolve_active_mineral_session(text, text) FROM PUBLIC, anon, authenticated;

-- -----------------------------------------------------------------------------
-- Strict Passkey Verification: One Passkey = Strictly One User/Device
-- -----------------------------------------------------------------------------
DROP FUNCTION IF EXISTS public.verify_guest_passkey(text);
DROP FUNCTION IF EXISTS public.verify_guest_passkey(text, text);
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

  -- Enforce strict per-mineral scoping before device claim so probing wrong mineral never claims the passkey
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

  -- Keep strictly 1 active session per passkey (revoke any prior session token)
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
    coalesce(v_pk.mineral_key, 'MULTI'),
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
    'message', 'Passkey verified! This passkey is now bound exclusively to this browser/device.',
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
-- Update Customer Map Gate & Coordinate RPCs to pass p_device_id
-- -----------------------------------------------------------------------------
DROP FUNCTION IF EXISTS public.get_mineral_access_gate(text);
DROP FUNCTION IF EXISTS public.get_mineral_access_gate(text, text);
DROP FUNCTION IF EXISTS public.get_mineral_access_gate(text, text, text);
CREATE OR REPLACE FUNCTION public.get_mineral_access_gate(
  p_mineral_key text,
  p_session_token text DEFAULT NULL,
  p_device_id text DEFAULT NULL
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

  IF trim(coalesce(p_session_token, '')) <> '' THEN
    SELECT * INTO v_sess
    FROM public._resolve_active_mineral_session(p_session_token, p_device_id)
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

REVOKE ALL ON FUNCTION public.get_mineral_access_gate(text, text, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_mineral_access_gate(text, text, text) TO anon, authenticated, service_role;

DROP FUNCTION IF EXISTS public.get_location_access_and_coordinates(text);
DROP FUNCTION IF EXISTS public.get_location_access_and_coordinates(text, text);
DROP FUNCTION IF EXISTS public.get_location_access_and_coordinates(text, text, text);
CREATE OR REPLACE FUNCTION public.get_location_access_and_coordinates(
  p_location_key text,
  p_session_token text DEFAULT NULL,
  p_device_id text DEFAULT NULL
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

  IF trim(coalesce(p_session_token, '')) <> '' THEN
    SELECT * INTO v_sess
    FROM public._resolve_active_mineral_session(p_session_token, p_device_id)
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

REVOKE ALL ON FUNCTION public.get_location_access_and_coordinates(text, text, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_location_access_and_coordinates(text, text, text) TO anon, authenticated, service_role;
