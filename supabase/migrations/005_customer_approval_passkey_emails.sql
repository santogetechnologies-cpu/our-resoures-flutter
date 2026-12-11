-- =============================================================================
-- Migration: 005_customer_approval_passkey_emails.sql
-- Description: Customer Registration Approval Workflow, 11 Minerals Passkey
--              Verification + Rate Limiting, Audit Logs, and Resend Email Logs
-- =============================================================================

CREATE EXTENSION IF NOT EXISTS pgcrypto WITH SCHEMA extensions;

-- -----------------------------------------------------------------------------
-- 1. Customer Profiles (Registration Approval State synced with auth.users)
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.customer_profiles (
  user_id uuid PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
  email text NOT NULL DEFAULT '',
  full_name text NOT NULL DEFAULT '',
  mobile_number text NOT NULL DEFAULT '',
  approval_status text NOT NULL DEFAULT 'Pending'
    CHECK (approval_status IN ('Pending', 'Approved', 'Rejected')),
  rejection_reason text NULL,
  approved_at timestamptz NULL,
  approved_by uuid NULL REFERENCES public.admin_users(user_id) ON DELETE SET NULL,
  rejected_at timestamptz NULL,
  rejected_by uuid NULL REFERENCES public.admin_users(user_id) ON DELETE SET NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_customer_profiles_status
  ON public.customer_profiles (approval_status, created_at DESC);

ALTER TABLE public.customer_profiles ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON TABLE public.customer_profiles FROM PUBLIC, anon;
GRANT SELECT ON TABLE public.customer_profiles TO authenticated;
GRANT ALL ON TABLE public.customer_profiles TO service_role;

DROP POLICY IF EXISTS "Users read own customer profile and admins read all"
  ON public.customer_profiles;
CREATE POLICY "Users read own customer profile and admins read all"
  ON public.customer_profiles
  FOR SELECT
  TO authenticated
  USING (auth.uid() = user_id OR public.is_admin());

DROP POLICY IF EXISTS "Only admins can modify customer_profiles directly"
  ON public.customer_profiles;
CREATE POLICY "Only admins can modify customer_profiles directly"
  ON public.customer_profiles
  FOR ALL
  TO authenticated
  USING (public.is_admin())
  WITH CHECK (public.is_admin());

DROP TRIGGER IF EXISTS trg_customer_profiles_updated_at ON public.customer_profiles;
CREATE TRIGGER trg_customer_profiles_updated_at
  BEFORE UPDATE ON public.customer_profiles
  FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

-- Automatically create a Pending customer profile on new auth.users signup
CREATE OR REPLACE FUNCTION public.handle_new_auth_user_profile()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth
AS $$
DECLARE
  v_is_admin boolean := false;
  v_full_name text;
  v_mobile text;
BEGIN
  SELECT EXISTS (
    SELECT 1 FROM public.admin_users au
    WHERE au.user_id = NEW.id AND au.is_active = true
  ) INTO v_is_admin;

  v_full_name := trim(coalesce(
    nullif(trim(coalesce(NEW.raw_user_meta_data->>'full_name', '')), ''),
    split_part(coalesce(NEW.email, ''), '@', 1)
  ));
  v_mobile := trim(coalesce(NEW.raw_user_meta_data->>'mobile_number', ''));

  INSERT INTO public.customer_profiles (
    user_id,
    email,
    full_name,
    mobile_number,
    approval_status,
    approved_at
  )
  VALUES (
    NEW.id,
    coalesce(NEW.email, ''),
    v_full_name,
    v_mobile,
    CASE WHEN v_is_admin THEN 'Approved' ELSE 'Pending' END,
    CASE WHEN v_is_admin THEN now() ELSE NULL END
  )
  ON CONFLICT (user_id) DO NOTHING;

  INSERT INTO public.admin_user_management_logs (
    actor_id,
    target_user_id,
    target_email,
    action,
    details
  )
  VALUES (
    NEW.id,
    NEW.id,
    coalesce(NEW.email, ''),
    'CUSTOMER_REGISTERED',
    jsonb_build_object(
      'full_name', v_full_name,
      'mobile_number', v_mobile
    )
  );

  RETURN NEW;
END;
$$;

-- Update admin_user_management_logs CHECK constraint first so trigger insert succeeds
ALTER TABLE public.admin_user_management_logs
  DROP CONSTRAINT IF EXISTS admin_user_management_logs_action_check;
ALTER TABLE public.admin_user_management_logs
  ADD CONSTRAINT admin_user_management_logs_action_check
  CHECK (
    action IN (
      'CUSTOMER_REGISTERED',
      'APPROVE_REGISTRATION',
      'REJECT_REGISTRATION',
      'CONFIRM_EMAIL',
      'SUSPEND',
      'UNSUSPEND',
      'GRANT_ADMIN',
      'REVOKE_ADMIN',
      'UPDATE_PROFILE',
      'DELETE_USER'
    )
  );

DROP TRIGGER IF EXISTS trg_sync_customer_profile_on_auth_insert ON auth.users;
CREATE TRIGGER trg_sync_customer_profile_on_auth_insert
  AFTER INSERT ON auth.users
  FOR EACH ROW EXECUTE FUNCTION public.handle_new_auth_user_profile();

-- Backfill existing users cleanly: active admins and previously confirmed users -> Approved; unconfirmed -> Pending
INSERT INTO public.customer_profiles (
  user_id,
  email,
  full_name,
  mobile_number,
  approval_status,
  approved_at,
  created_at
)
SELECT
  u.id,
  coalesce(u.email, ''),
  coalesce(
    nullif(trim(coalesce(u.raw_user_meta_data->>'full_name', '')), ''),
    split_part(coalesce(u.email, ''), '@', 1)
  ),
  trim(coalesce(u.raw_user_meta_data->>'mobile_number', '')),
  CASE
    WHEN coalesce(au.is_active, false) OR u.email_confirmed_at IS NOT NULL THEN 'Approved'
    ELSE 'Pending'
  END,
  CASE
    WHEN coalesce(au.is_active, false) OR u.email_confirmed_at IS NOT NULL THEN coalesce(u.email_confirmed_at, now())
    ELSE NULL
  END,
  u.created_at
FROM auth.users u
LEFT JOIN public.admin_users au ON au.user_id = u.id
ON CONFLICT (user_id) DO NOTHING;

-- -----------------------------------------------------------------------------
-- 2. Extend Passkeys & Location Requests for Passkey-Verified Location Access
-- -----------------------------------------------------------------------------
ALTER TABLE public.mineral_passkeys
  ALTER COLUMN request_id DROP NOT NULL;

ALTER TABLE public.mineral_passkeys
  ADD COLUMN IF NOT EXISTS user_id uuid NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  ADD COLUMN IF NOT EXISTS location_request_id uuid NULL REFERENCES public.mineral_location_access_requests(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS activated_at timestamptz NULL,
  ADD COLUMN IF NOT EXISTS activated_by_user_id uuid NULL REFERENCES auth.users(id) ON DELETE SET NULL;

CREATE INDEX IF NOT EXISTS idx_mineral_passkeys_user_id
  ON public.mineral_passkeys (user_id, status, expires_at DESC);

CREATE INDEX IF NOT EXISTS idx_mineral_passkeys_loc_req_id
  ON public.mineral_passkeys (location_request_id);

ALTER TABLE public.mineral_location_access_requests
  ADD COLUMN IF NOT EXISTS requires_passkey boolean NOT NULL DEFAULT false,
  ADD COLUMN IF NOT EXISTS passkey_id uuid NULL REFERENCES public.mineral_passkeys(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS passkey_verified_at timestamptz NULL;

CREATE INDEX IF NOT EXISTS idx_loc_access_passkey_id
  ON public.mineral_location_access_requests (passkey_id);

-- Extend mineral_location_access_logs action CHECK constraint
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
      'COORDINATES_ACCESSED',
      'ACCESS_DENIED',
      'PASSKEY_GENERATED',
      'PASSKEY_VERIFIED',
      'PASSKEY_INVALID',
      'PASSKEY_EXPIRED',
      'RATE_LIMITED'
    )
  );

-- -----------------------------------------------------------------------------
-- 3. Passkey Verification Rate-Limiting Attempts Table
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.passkey_verification_attempts (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  email text NOT NULL DEFAULT '',
  succeeded boolean NOT NULL DEFAULT false,
  failure_code text NULL,
  attempted_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_passkey_attempts_user_time
  ON public.passkey_verification_attempts (user_id, attempted_at DESC);

ALTER TABLE public.passkey_verification_attempts ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON TABLE public.passkey_verification_attempts FROM PUBLIC, anon;
GRANT SELECT ON TABLE public.passkey_verification_attempts TO authenticated;
GRANT ALL ON TABLE public.passkey_verification_attempts TO service_role;

DROP POLICY IF EXISTS "Only admins can read passkey_verification_attempts"
  ON public.passkey_verification_attempts;
CREATE POLICY "Only admins can read passkey_verification_attempts"
  ON public.passkey_verification_attempts
  FOR SELECT
  TO authenticated
  USING (public.is_admin());

-- -----------------------------------------------------------------------------
-- 4. Email Notification Logs & Idempotency Table
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.email_notification_logs (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  event_type text NOT NULL CHECK (
    event_type IN (
      'CUSTOMER_REGISTERED_ADMIN',
      'CUSTOMER_APPROVED',
      'CUSTOMER_REJECTED',
      'CUSTOMER_DELETED',
      'MINERAL_REQUEST_ADMIN',
      'MINERAL_REQUEST_APPROVED_PASSKEY',
      'MINERAL_REQUEST_REJECTED',
      'MINERAL_REQUEST_REVOKED'
    )
  ),
  idempotency_key text NOT NULL UNIQUE,
  recipient_email text NOT NULL,
  subject text NOT NULL,
  related_user_id uuid NULL REFERENCES auth.users(id) ON DELETE SET NULL,
  related_request_id uuid NULL REFERENCES public.mineral_location_access_requests(id) ON DELETE SET NULL,
  status text NOT NULL DEFAULT 'Pending' CHECK (status IN ('Pending', 'Sent', 'Failed')),
  provider_message_id text NULL,
  error_message text NULL,
  attempts integer NOT NULL DEFAULT 1,
  created_at timestamptz NOT NULL DEFAULT now(),
  sent_at timestamptz NULL
);

CREATE INDEX IF NOT EXISTS idx_email_logs_created_at
  ON public.email_notification_logs (created_at DESC);

CREATE INDEX IF NOT EXISTS idx_email_logs_status
  ON public.email_notification_logs (status, created_at DESC);

ALTER TABLE public.email_notification_logs ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON TABLE public.email_notification_logs FROM PUBLIC, anon;
GRANT SELECT ON TABLE public.email_notification_logs TO authenticated;
GRANT ALL ON TABLE public.email_notification_logs TO service_role;

DROP POLICY IF EXISTS "Only admins can read email_notification_logs"
  ON public.email_notification_logs;
CREATE POLICY "Only admins can read email_notification_logs"
  ON public.email_notification_logs
  FOR SELECT
  TO authenticated
  USING (public.is_admin());

-- -----------------------------------------------------------------------------
-- 5. Tighten RLS on restricted_mineral_exact_coordinates (Account + Passkey)
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.has_active_verified_passkey(p_passkey_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT p_passkey_id IS NOT NULL AND EXISTS (
    SELECT 1
    FROM public.mineral_passkeys pk
    WHERE pk.id = p_passkey_id
      AND pk.status = 'Active'
      AND pk.expires_at > now()
      AND pk.activated_at IS NOT NULL
  );
$$;

REVOKE ALL ON FUNCTION public.has_active_verified_passkey(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.has_active_verified_passkey(uuid) TO authenticated;

DROP POLICY IF EXISTS "Only approved users or admins can read exact coordinates"
  ON public.restricted_mineral_exact_coordinates;
CREATE POLICY "Only approved users or admins can read exact coordinates"
  ON public.restricted_mineral_exact_coordinates
  FOR SELECT
  TO authenticated
  USING (
    public.is_admin()
    OR (
      EXISTS (
        SELECT 1
        FROM public.customer_profiles cp
        WHERE cp.user_id = auth.uid()
          AND cp.approval_status = 'Approved'
      )
      AND EXISTS (
        SELECT 1
        FROM public.mineral_location_access_requests r
        WHERE r.user_id = auth.uid()
          AND r.location_key = restricted_mineral_exact_coordinates.location_key
          AND r.status = 'Approved'
          AND (
            r.requires_passkey = false
            OR (
              r.passkey_verified_at IS NOT NULL
              AND public.has_active_verified_passkey(r.passkey_id)
            )
          )
      )
    )
  );

-- -----------------------------------------------------------------------------
-- 6. Helper & Customer RPCs
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.is_approved_customer()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT public.is_admin() OR EXISTS (
    SELECT 1
    FROM public.customer_profiles cp
    WHERE cp.user_id = auth.uid()
      AND cp.approval_status = 'Approved'
  );
$$;

DROP FUNCTION IF EXISTS public.get_my_account_status();
CREATE OR REPLACE FUNCTION public.get_my_account_status()
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth
AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_cp public.customer_profiles%ROWTYPE;
  v_user auth.users%ROWTYPE;
  v_is_admin boolean := false;
BEGIN
  IF v_uid IS NULL THEN
    RETURN jsonb_build_object(
      'authenticated', false,
      'approval_status', 'Unauthenticated'
    );
  END IF;

  v_is_admin := public.is_admin();

  SELECT * INTO v_user FROM auth.users WHERE id = v_uid;
  SELECT * INTO v_cp FROM public.customer_profiles WHERE user_id = v_uid;

  IF NOT FOUND THEN
    RETURN jsonb_build_object(
      'authenticated', true,
      'user_id', v_uid,
      'email', coalesce(v_user.email, ''),
      'full_name', coalesce(v_user.raw_user_meta_data->>'full_name', ''),
      'mobile_number', coalesce(v_user.raw_user_meta_data->>'mobile_number', ''),
      'is_admin', v_is_admin,
      'approval_status', CASE WHEN v_is_admin THEN 'Approved' ELSE 'Pending' END
    );
  END IF;

  RETURN jsonb_build_object(
    'authenticated', true,
    'user_id', v_uid,
    'email', coalesce(nullif(v_cp.email, ''), v_user.email, ''),
    'full_name', v_cp.full_name,
    'mobile_number', v_cp.mobile_number,
    'is_admin', v_is_admin,
    'approval_status', CASE WHEN v_is_admin THEN 'Approved' ELSE v_cp.approval_status END,
    'rejection_reason', v_cp.rejection_reason,
    'approved_at', v_cp.approved_at,
    'rejected_at', v_cp.rejected_at,
    'created_at', v_cp.created_at
  );
END;
$$;

-- Customer Passkey Verification (with 5-attempt / 15-min rate limiting)
DROP FUNCTION IF EXISTS public.verify_customer_passkey(text, uuid);
CREATE OR REPLACE FUNCTION public.verify_customer_passkey(
  p_passkey text,
  p_request_id uuid DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, extensions
AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_email text;
  v_user_name text;
  v_cp_status text;
  v_is_admin boolean := false;
  v_recent_failures integer := 0;
  v_normalized text;
  v_hash text;
  v_pk public.mineral_passkeys%ROWTYPE;
  v_unlocked_count integer := 0;
BEGIN
  IF v_uid IS NULL THEN
    RETURN jsonb_build_object(
      'valid', false,
      'code', 'AUTH_REQUIRED',
      'message', 'Please sign in before verifying your passkey.'
    );
  END IF;

  v_is_admin := public.is_admin();

  SELECT u.email,
         coalesce(cp.full_name, u.raw_user_meta_data->>'full_name', ''),
         coalesce(cp.approval_status, 'Pending')
  INTO v_email, v_user_name, v_cp_status
  FROM auth.users u
  LEFT JOIN public.customer_profiles cp ON cp.user_id = u.id
  WHERE u.id = v_uid;

  IF NOT v_is_admin AND v_cp_status <> 'Approved' THEN
    RETURN jsonb_build_object(
      'valid', false,
      'code', 'ACCOUNT_NOT_APPROVED',
      'message', CASE
        WHEN v_cp_status = 'Rejected' THEN 'Your account registration was rejected.'
        ELSE 'Your account is pending administrator approval.'
      END
    );
  END IF;

  SELECT count(*)::integer INTO v_recent_failures
  FROM public.passkey_verification_attempts
  WHERE user_id = v_uid
    AND succeeded = false
    AND attempted_at > now() - interval '15 minutes';

  IF v_recent_failures >= 5 THEN
    INSERT INTO public.mineral_location_access_logs (
      request_id, user_id, user_name, user_email, mineral_key, location_key, action, actor_id, details
    )
    VALUES (
      p_request_id, v_uid, coalesce(v_user_name, ''), coalesce(v_email, ''), 'SYSTEM', 'PASSKEY',
      'RATE_LIMITED', v_uid, jsonb_build_object('recent_failures', v_recent_failures)
    );

    RETURN jsonb_build_object(
      'valid', false,
      'code', 'RATE_LIMITED',
      'message', 'Too many failed passkey attempts (5 in 15 minutes). Please wait 15 minutes before trying again.'
    );
  END IF;

  v_normalized := upper(trim(coalesce(p_passkey, '')));
  IF v_normalized = '' THEN
    RETURN jsonb_build_object(
      'valid', false,
      'code', 'PASSKEY_REQUIRED',
      'message', 'Please enter the passkey sent to your registered email.'
    );
  END IF;

  v_hash := encode(digest('alamri_mineral_pk_v1:' || v_normalized, 'sha256'), 'hex');

  SELECT * INTO v_pk
  FROM public.mineral_passkeys
  WHERE passkey_hash = v_hash
  LIMIT 1;

  IF NOT FOUND THEN
    INSERT INTO public.passkey_verification_attempts (user_id, email, succeeded, failure_code)
    VALUES (v_uid, coalesce(v_email, ''), false, 'INVALID_PASSKEY');

    INSERT INTO public.mineral_location_access_logs (
      request_id, user_id, user_name, user_email, mineral_key, location_key, action, actor_id, details
    )
    VALUES (
      p_request_id, v_uid, coalesce(v_user_name, ''), coalesce(v_email, ''), 'SYSTEM', 'PASSKEY',
      'PASSKEY_INVALID', v_uid, jsonb_build_object('reason', 'hash_not_found')
    );

    RETURN jsonb_build_object(
      'valid', false,
      'code', 'INVALID_PASSKEY',
      'message', 'Invalid passkey. Please verify the code from your approval email.'
    );
  END IF;

  IF (v_pk.user_id IS NOT NULL AND v_pk.user_id <> v_uid)
     OR (v_pk.user_id IS NULL AND v_pk.normalized_email <> lower(trim(coalesce(v_email, '')))) THEN
    INSERT INTO public.passkey_verification_attempts (user_id, email, succeeded, failure_code)
    VALUES (v_uid, coalesce(v_email, ''), false, 'EMAIL_MISMATCH');

    RETURN jsonb_build_object(
      'valid', false,
      'code', 'EMAIL_MISMATCH',
      'message', 'This passkey belongs to another registered customer account.'
    );
  END IF;

  IF v_pk.status = 'Revoked' THEN
    INSERT INTO public.passkey_verification_attempts (user_id, email, succeeded, failure_code)
    VALUES (v_uid, coalesce(v_email, ''), false, 'REVOKED');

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
    INSERT INTO public.passkey_verification_attempts (user_id, email, succeeded, failure_code)
    VALUES (v_uid, coalesce(v_email, ''), false, 'EXPIRED');

    INSERT INTO public.mineral_location_access_logs (
      request_id, user_id, user_name, user_email, mineral_key, location_key, action, actor_id, details
    )
    VALUES (
      coalesce(p_request_id, v_pk.location_request_id), v_uid, coalesce(v_user_name, ''), coalesce(v_email, ''), 'SYSTEM', 'PASSKEY',
      'PASSKEY_EXPIRED', v_uid, jsonb_build_object('passkey_id', v_pk.id)
    );

    RETURN jsonb_build_object(
      'valid', false,
      'code', 'EXPIRED',
      'message', 'This passkey has expired. Please submit a new access request.'
    );
  END IF;

  -- Mark passkey activated & link any Approved requests tied to this passkey
  UPDATE public.mineral_passkeys
  SET user_id = coalesce(user_id, v_uid),
      activated_at = coalesce(activated_at, now()),
      activated_by_user_id = coalesce(activated_by_user_id, v_uid),
      last_used_at = now(),
      use_count = use_count + 1
  WHERE id = v_pk.id;

  UPDATE public.mineral_location_access_requests
  SET passkey_verified_at = now()
  WHERE user_id = v_uid
    AND status = 'Approved'
    AND (
      passkey_id = v_pk.id
      OR (p_request_id IS NOT NULL AND id = p_request_id AND passkey_id IS NULL)
    );
  GET DIAGNOSTICS v_unlocked_count = ROW_COUNT;

  -- Also check that at least one approved request exists for this passkey
  IF v_unlocked_count = 0 THEN
    SELECT count(*)::integer INTO v_unlocked_count
    FROM public.mineral_location_access_requests
    WHERE user_id = v_uid
      AND status = 'Approved'
      AND passkey_id = v_pk.id;
  END IF;

  IF v_unlocked_count = 0 THEN
    INSERT INTO public.passkey_verification_attempts (user_id, email, succeeded, failure_code)
    VALUES (v_uid, coalesce(v_email, ''), false, 'NO_ACTIVE_APPROVAL');

    RETURN jsonb_build_object(
      'valid', false,
      'code', 'NOT_APPROVED',
      'message', 'No active approved access request matches this passkey.'
    );
  END IF;

  INSERT INTO public.passkey_verification_attempts (user_id, email, succeeded)
  VALUES (v_uid, coalesce(v_email, ''), true);

  INSERT INTO public.mineral_location_access_logs (
    request_id, user_id, user_name, user_email, mineral_key, location_key, action, actor_id, details
  )
  VALUES (
    coalesce(p_request_id, v_pk.location_request_id),
    v_uid,
    coalesce(v_user_name, ''),
    coalesce(v_email, ''),
    coalesce(v_pk.mineral_key, 'MULTI'),
    'PASSKEY_VERIFIED',
    'PASSKEY_VERIFIED',
    v_uid,
    jsonb_build_object('passkey_id', v_pk.id, 'unlocked_requests', v_unlocked_count)
  );

  RETURN jsonb_build_object(
    'valid', true,
    'code', 'AUTHORIZED',
    'message', 'Passkey verified! Protected 11 Minerals coordinates are now unlocked.',
    'passkey_hint', v_pk.passkey_hint,
    'expires_at', v_pk.expires_at,
    'unlocked_count', v_unlocked_count
  );
END;
$$;

-- -----------------------------------------------------------------------------
-- 7. Update get_location_access_and_coordinates (Admin full access + Account + Passkey)
-- -----------------------------------------------------------------------------
DROP FUNCTION IF EXISTS public.get_location_access_and_coordinates(text);
CREATE OR REPLACE FUNCTION public.get_location_access_and_coordinates(
  p_location_key text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, extensions
AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_is_admin boolean := false;
  v_cp public.customer_profiles%ROWTYPE;
  v_loc public.restricted_mineral_locations%ROWTYPE;
  v_req public.mineral_location_access_requests%ROWTYPE;
  v_pk public.mineral_passkeys%ROWTYPE;
  v_coords public.restricted_mineral_exact_coordinates%ROWTYPE;
  v_passkey_hint text := NULL;
  v_passkey_expires_at timestamptz := NULL;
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

  IF v_uid IS NULL THEN
    RETURN jsonb_build_object(
      'authorized', false,
      'status', 'Unauthenticated',
      'location_key', v_loc.location_key
    );
  END IF;

  v_is_admin := public.is_admin();

  -- Active Admins always retain full access to protected exact coordinates
  IF v_is_admin THEN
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

  SELECT * INTO v_cp
  FROM public.customer_profiles
  WHERE user_id = v_uid;

  IF FOUND AND v_cp.approval_status <> 'Approved' THEN
    RETURN jsonb_build_object(
      'authorized', false,
      'status', CASE
        WHEN v_cp.approval_status = 'Rejected' THEN 'AccountRejected'
        ELSE 'AccountPending'
      END,
      'admin_response', v_cp.rejection_reason,
      'location_key', v_loc.location_key
    );
  END IF;

  SELECT * INTO v_req
  FROM public.mineral_location_access_requests
  WHERE user_id = v_uid
    AND location_key = v_loc.location_key
  ORDER BY requested_at DESC
  LIMIT 1;

  IF NOT FOUND THEN
    RETURN jsonb_build_object(
      'authorized', false,
      'status', 'NotRequested',
      'location_key', v_loc.location_key
    );
  END IF;

  IF v_req.status <> 'Approved' THEN
    INSERT INTO public.mineral_location_access_logs (
      request_id, user_id, user_name, user_email, mineral_key, location_key, action, actor_id, details
    )
    VALUES (
      v_req.id, v_uid, v_req.user_name, v_req.user_email, v_loc.mineral_key, v_loc.location_key,
      'ACCESS_DENIED', v_uid, jsonb_build_object('status', v_req.status)
    );

    RETURN jsonb_build_object(
      'authorized', false,
      'status', v_req.status,
      'request_id', v_req.id,
      'requested_at', v_req.requested_at,
      'reviewed_at', v_req.reviewed_at,
      'admin_response', v_req.admin_response,
      'location_key', v_loc.location_key
    );
  END IF;

  -- Enforce passkey verification when request requires passkey
  IF v_req.requires_passkey = true THEN
    IF v_req.passkey_id IS NULL THEN
      RETURN jsonb_build_object(
        'authorized', false,
        'status', 'PasskeyRequired',
        'passkey_required', true,
        'request_id', v_req.id,
        'requested_at', v_req.requested_at,
        'reviewed_at', v_req.reviewed_at,
        'admin_response', v_req.admin_response,
        'location_key', v_loc.location_key
      );
    END IF;

    SELECT * INTO v_pk
    FROM public.mineral_passkeys
    WHERE id = v_req.passkey_id;

    IF NOT FOUND OR v_pk.status = 'Revoked' THEN
      RETURN jsonb_build_object(
        'authorized', false,
        'status', 'Revoked',
        'passkey_required', false,
        'request_id', v_req.id,
        'requested_at', v_req.requested_at,
        'reviewed_at', v_req.reviewed_at,
        'admin_response', v_req.admin_response,
        'location_key', v_loc.location_key
      );
    END IF;

    IF v_pk.status = 'Expired' OR v_pk.expires_at <= now() THEN
      IF v_pk.status = 'Active' THEN
        UPDATE public.mineral_passkeys SET status = 'Expired' WHERE id = v_pk.id;
      END IF;
      RETURN jsonb_build_object(
        'authorized', false,
        'status', 'PasskeyExpired',
        'passkey_required', true,
        'passkey_hint', v_pk.passkey_hint,
        'passkey_expires_at', v_pk.expires_at,
        'request_id', v_req.id,
        'requested_at', v_req.requested_at,
        'reviewed_at', v_req.reviewed_at,
        'admin_response', v_req.admin_response,
        'location_key', v_loc.location_key
      );
    END IF;

    IF v_req.passkey_verified_at IS NULL OR v_pk.activated_at IS NULL THEN
      RETURN jsonb_build_object(
        'authorized', false,
        'status', 'PasskeyRequired',
        'passkey_required', true,
        'passkey_hint', v_pk.passkey_hint,
        'passkey_expires_at', v_pk.expires_at,
        'request_id', v_req.id,
        'requested_at', v_req.requested_at,
        'reviewed_at', v_req.reviewed_at,
        'admin_response', v_req.admin_response,
        'location_key', v_loc.location_key
      );
    END IF;

    v_passkey_hint := v_pk.passkey_hint;
    v_passkey_expires_at := v_pk.expires_at;
  END IF;

  SELECT * INTO v_coords
  FROM public.restricted_mineral_exact_coordinates
  WHERE location_key = v_loc.location_key;

  INSERT INTO public.mineral_location_access_logs (
    request_id, user_id, user_name, user_email, mineral_key, location_key, action, actor_id, details
  )
  VALUES (
    v_req.id, v_uid, v_req.user_name, v_req.user_email, v_loc.mineral_key, v_loc.location_key,
    'COORDINATES_ACCESSED', v_uid, '{}'::jsonb
  );

  RETURN jsonb_build_object(
    'authorized', true,
    'status', 'Approved',
    'request_id', v_req.id,
    'requested_at', v_req.requested_at,
    'reviewed_at', v_req.reviewed_at,
    'admin_response', v_req.admin_response,
    'passkey_hint', v_passkey_hint,
    'passkey_expires_at', v_passkey_expires_at,
    'location_key', v_loc.location_key,
    'exact_latitude', v_coords.exact_latitude,
    'exact_longitude', v_coords.exact_longitude
  );
END;
$$;

-- -----------------------------------------------------------------------------
-- 8. Update Submit Request RPCs to enforce customer approval status
-- -----------------------------------------------------------------------------
DROP FUNCTION IF EXISTS public.submit_location_access_request(text, text, text);
CREATE OR REPLACE FUNCTION public.submit_location_access_request(
  p_location_key text,
  p_user_name text DEFAULT NULL,
  p_notes text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, extensions
AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_email text;
  v_meta_name text;
  v_meta_mobile text;
  v_cp_status text;
  v_clean_name text;
  v_loc public.restricted_mineral_locations%ROWTYPE;
  v_existing public.mineral_location_access_requests%ROWTYPE;
  v_created public.mineral_location_access_requests%ROWTYPE;
BEGIN
  IF v_uid IS NULL THEN
    RETURN jsonb_build_object(
      'success', false,
      'code', 'AUTH_REQUIRED',
      'message', 'Please sign in before requesting exact location access.'
    );
  END IF;

  SELECT u.email,
         coalesce(cp.full_name, u.raw_user_meta_data->>'full_name', ''),
         nullif(trim(coalesce(cp.mobile_number, u.raw_user_meta_data->>'mobile_number', '')), ''),
         coalesce(cp.approval_status, 'Pending')
  INTO v_email, v_meta_name, v_meta_mobile, v_cp_status
  FROM auth.users u
  LEFT JOIN public.customer_profiles cp ON cp.user_id = u.id
  WHERE u.id = v_uid;

  IF NOT public.is_admin() AND v_cp_status <> 'Approved' THEN
    RETURN jsonb_build_object(
      'success', false,
      'code', 'ACCOUNT_NOT_APPROVED',
      'message', CASE
        WHEN v_cp_status = 'Rejected' THEN 'Your account registration was rejected by the administrator.'
        ELSE 'Your account is pending administrator approval. Access requests can be submitted once approved.'
      END
    );
  END IF;

  v_clean_name := trim(coalesce(nullif(trim(coalesce(p_user_name, '')), ''), v_meta_name, split_part(coalesce(v_email, ''), '@', 1)));
  IF length(v_clean_name) < 2 THEN
    RETURN jsonb_build_object(
      'success', false,
      'code', 'NAME_REQUIRED',
      'message', 'Please provide your full name (at least 2 characters).'
    );
  END IF;

  IF length(trim(coalesce(p_notes, ''))) < 3 THEN
    RETURN jsonb_build_object(
      'success', false,
      'code', 'NOTES_REQUIRED',
      'message', 'Purpose / request note is required (min 3 characters).'
    );
  END IF;

  SELECT * INTO v_loc
  FROM public.restricted_mineral_locations
  WHERE location_key = trim(coalesce(p_location_key, ''));

  IF NOT FOUND THEN
    RETURN jsonb_build_object(
      'success', false,
      'code', 'INVALID_LOCATION',
      'message', 'Selected mineral location was not found.'
    );
  END IF;

  SELECT * INTO v_existing
  FROM public.mineral_location_access_requests
  WHERE user_id = v_uid
    AND location_key = v_loc.location_key
    AND status = 'Approved'
  ORDER BY requested_at DESC
  LIMIT 1;

  IF FOUND THEN
    RETURN jsonb_build_object(
      'success', false,
      'code', 'ALREADY_APPROVED',
      'status', 'Approved',
      'request_id', v_existing.id,
      'message', 'Exact location access is already approved for this mineral location.'
    );
  END IF;

  SELECT * INTO v_existing
  FROM public.mineral_location_access_requests
  WHERE user_id = v_uid
    AND location_key = v_loc.location_key
    AND status = 'Pending'
  ORDER BY requested_at DESC
  LIMIT 1;

  IF FOUND THEN
    RETURN jsonb_build_object(
      'success', false,
      'code', 'DUPLICATE_PENDING',
      'status', 'Pending',
      'request_id', v_existing.id,
      'message', 'A pending access request already exists for this location.'
    );
  END IF;

  INSERT INTO public.mineral_location_access_requests (
    user_id, user_name, user_email, mobile_number, mineral_key, location_key,
    location_name, region, request_notes, status
  )
  VALUES (
    v_uid, v_clean_name, coalesce(v_email, ''), v_meta_mobile, v_loc.mineral_key,
    v_loc.location_key, v_loc.location_name, v_loc.region,
    nullif(trim(coalesce(p_notes, '')), ''), 'Pending'
  )
  RETURNING * INTO v_created;

  INSERT INTO public.mineral_location_access_logs (
    request_id, user_id, user_name, user_email, mineral_key, location_key, action, actor_id, details
  )
  VALUES (
    v_created.id, v_uid, v_created.user_name, v_created.user_email, v_created.mineral_key,
    v_created.location_key, 'REQUEST_SUBMITTED', v_uid,
    jsonb_build_object('location_name', v_loc.location_name, 'region', v_loc.region)
  );

  RETURN jsonb_build_object(
    'success', true,
    'code', 'CREATED',
    'status', v_created.status,
    'request_id', v_created.id,
    'created_request_ids', jsonb_build_array(v_created.id),
    'requested_at', v_created.requested_at,
    'message', 'Your 11 Minerals exact location access request has been sent to the administrator.'
  );
END;
$$;

DROP FUNCTION IF EXISTS public.submit_multi_mineral_location_requests(text, text[], text, text);
CREATE OR REPLACE FUNCTION public.submit_multi_mineral_location_requests(
  p_primary_location_key text,
  p_mineral_keys text[],
  p_user_name text DEFAULT NULL,
  p_notes text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, extensions
AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_email text;
  v_meta_name text;
  v_meta_mobile text;
  v_cp_status text;
  v_clean_name text;
  v_primary_loc public.restricted_mineral_locations%ROWTYPE;
  v_target_loc public.restricted_mineral_locations%ROWTYPE;
  v_mineral text;
  v_existing public.mineral_location_access_requests%ROWTYPE;
  v_created public.mineral_location_access_requests%ROWTYPE;
  v_created_count integer := 0;
  v_skipped_count integer := 0;
  v_created_ids uuid[] := ARRAY[]::uuid[];
  v_created_minerals text[] := ARRAY[]::text[];
  v_skipped_minerals text[] := ARRAY[]::text[];
  v_first_id uuid;
BEGIN
  IF v_uid IS NULL THEN
    RETURN jsonb_build_object(
      'success', false,
      'code', 'AUTH_REQUIRED',
      'message', 'Please sign in before requesting exact location access.'
    );
  END IF;

  IF p_mineral_keys IS NULL OR array_length(p_mineral_keys, 1) IS NULL THEN
    RETURN jsonb_build_object(
      'success', false,
      'code', 'INVALID_SELECTION',
      'message', 'Please tick at least one mineral to request.'
    );
  END IF;

  SELECT u.email,
         coalesce(cp.full_name, u.raw_user_meta_data->>'full_name', ''),
         nullif(trim(coalesce(cp.mobile_number, u.raw_user_meta_data->>'mobile_number', '')), ''),
         coalesce(cp.approval_status, 'Pending')
  INTO v_email, v_meta_name, v_meta_mobile, v_cp_status
  FROM auth.users u
  LEFT JOIN public.customer_profiles cp ON cp.user_id = u.id
  WHERE u.id = v_uid;

  IF NOT public.is_admin() AND v_cp_status <> 'Approved' THEN
    RETURN jsonb_build_object(
      'success', false,
      'code', 'ACCOUNT_NOT_APPROVED',
      'message', CASE
        WHEN v_cp_status = 'Rejected' THEN 'Your account registration was rejected by the administrator.'
        ELSE 'Your account is pending administrator approval. Access requests can be submitted once approved.'
      END
    );
  END IF;

  v_clean_name := trim(coalesce(nullif(trim(coalesce(p_user_name, '')), ''), v_meta_name, split_part(coalesce(v_email, ''), '@', 1)));
  IF length(v_clean_name) < 2 THEN
    RETURN jsonb_build_object(
      'success', false,
      'code', 'NAME_REQUIRED',
      'message', 'Please provide your full name (at least 2 characters).'
    );
  END IF;

  IF length(trim(coalesce(p_notes, ''))) < 3 THEN
    RETURN jsonb_build_object(
      'success', false,
      'code', 'NOTES_REQUIRED',
      'message', 'Purpose / request note is required (min 3 characters).'
    );
  END IF;

  IF trim(coalesce(p_primary_location_key, '')) <> '' THEN
    SELECT * INTO v_primary_loc
    FROM public.restricted_mineral_locations
    WHERE location_key = trim(coalesce(p_primary_location_key, ''));
  END IF;

  FOR v_mineral IN
    SELECT DISTINCT trim(m)
    FROM unnest(p_mineral_keys) AS m
    WHERE trim(m) <> ''
  LOOP
    IF v_primary_loc.location_key IS NOT NULL AND v_mineral = v_primary_loc.mineral_key THEN
      v_target_loc := v_primary_loc;
    ELSE
      IF v_primary_loc.region IS NOT NULL AND v_primary_loc.region <> '' THEN
        SELECT * INTO v_target_loc
        FROM public.restricted_mineral_locations
        WHERE mineral_key = v_mineral
          AND region = v_primary_loc.region
        ORDER BY sort_index ASC
        LIMIT 1;
      END IF;

      IF NOT FOUND OR v_target_loc.location_key IS NULL THEN
        SELECT * INTO v_target_loc
        FROM public.restricted_mineral_locations
        WHERE mineral_key = v_mineral
        ORDER BY sort_index ASC
        LIMIT 1;
      END IF;
    END IF;

    IF v_target_loc.location_key IS NULL THEN
      CONTINUE;
    END IF;

    SELECT * INTO v_existing
    FROM public.mineral_location_access_requests
    WHERE user_id = v_uid
      AND location_key = v_target_loc.location_key
      AND status IN ('Approved', 'Pending')
    ORDER BY requested_at DESC
    LIMIT 1;

    IF FOUND THEN
      v_skipped_count := v_skipped_count + 1;
      v_skipped_minerals := array_append(v_skipped_minerals, v_mineral);
      CONTINUE;
    END IF;

    INSERT INTO public.mineral_location_access_requests (
      user_id, user_name, user_email, mobile_number, mineral_key, location_key,
      location_name, region, request_notes, status
    )
    VALUES (
      v_uid, v_clean_name, coalesce(v_email, ''), v_meta_mobile,
      v_target_loc.mineral_key, v_target_loc.location_key,
      v_target_loc.location_name, v_target_loc.region,
      nullif(trim(coalesce(p_notes, '')), ''), 'Pending'
    )
    RETURNING * INTO v_created;

    IF v_first_id IS NULL THEN
      v_first_id := v_created.id;
    END IF;

    v_created_count := v_created_count + 1;
    v_created_ids := array_append(v_created_ids, v_created.id);
    v_created_minerals := array_append(v_created_minerals, v_mineral);

    INSERT INTO public.mineral_location_access_logs (
      request_id, user_id, user_name, user_email, mineral_key, location_key, action, actor_id, details
    )
    VALUES (
      v_created.id, v_uid, v_created.user_name, v_created.user_email,
      v_created.mineral_key, v_created.location_key, 'REQUEST_SUBMITTED', v_uid,
      jsonb_build_object(
        'location_name', v_target_loc.location_name,
        'region', v_target_loc.region,
        'batch_request', true
      )
    );
  END LOOP;

  IF v_created_count = 0 AND v_skipped_count > 0 THEN
    RETURN jsonb_build_object(
      'success', false,
      'code', 'DUPLICATE_PENDING',
      'status', 'Pending',
      'created_count', 0,
      'skipped_count', v_skipped_count,
      'message', format('All %s selected mineral(s) already have a pending or approved request.', v_skipped_count)
    );
  END IF;

  IF v_created_count = 0 THEN
    RETURN jsonb_build_object(
      'success', false,
      'code', 'INVALID_SELECTION',
      'message', 'No valid locations were found for the selected minerals.'
    );
  END IF;

  RETURN jsonb_build_object(
    'success', true,
    'code', 'CREATED',
    'status', 'Pending',
    'request_id', v_first_id,
    'created_request_ids', to_jsonb(v_created_ids),
    'created_count', v_created_count,
    'skipped_count', v_skipped_count,
    'created_minerals', v_created_minerals,
    'skipped_minerals', v_skipped_minerals,
    'message', CASE
      WHEN v_skipped_count > 0 THEN
        format('Submitted %s exact location request(s) to the administrator (%s already pending/approved skipped).', v_created_count, v_skipped_count)
      ELSE
        format('Submitted %s exact location access request(s) to the administrator.', v_created_count)
    END
  );
END;
$$;

-- -----------------------------------------------------------------------------
-- 9. Update Admin RPCs (admin_list_users & admin_manage_user)
-- -----------------------------------------------------------------------------
DROP FUNCTION IF EXISTS public.admin_list_users();
CREATE OR REPLACE FUNCTION public.admin_list_users()
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, extensions
AS $$
DECLARE
  v_result jsonb;
BEGIN
  IF NOT public.is_admin() THEN
    RAISE EXCEPTION 'Unauthorized: Administrator privileges required';
  END IF;

  SELECT coalesce(jsonb_agg(row_obj ORDER BY created_at DESC), '[]'::jsonb)
  INTO v_result
  FROM (
    SELECT jsonb_build_object(
      'user_id', u.id,
      'email', coalesce(u.email, ''),
      'full_name', coalesce(
        nullif(trim(coalesce(cp.full_name, u.raw_user_meta_data->>'full_name', '')), ''),
        split_part(coalesce(u.email, ''), '@', 1)
      ),
      'mobile_number', coalesce(trim(coalesce(cp.mobile_number, u.raw_user_meta_data->>'mobile_number', '')), ''),
      'is_admin', coalesce(au.is_active, false),
      'admin_role', CASE WHEN coalesce(au.is_active, false) THEN au.role ELSE NULL END,
      'approval_status', CASE
        WHEN coalesce(au.is_active, false) THEN 'Approved'
        ELSE coalesce(cp.approval_status, CASE WHEN u.email_confirmed_at IS NOT NULL THEN 'Approved' ELSE 'Pending' END)
      END,
      'rejection_reason', cp.rejection_reason,
      'approved_at', cp.approved_at,
      'rejected_at', cp.rejected_at,
      'email_confirmed_at', u.email_confirmed_at,
      'last_sign_in_at', u.last_sign_in_at,
      'banned_until', u.banned_until,
      'created_at', u.created_at,
      'total_requests', coalesce(req_stats.total_requests, 0),
      'pending_requests', coalesce(req_stats.pending_requests, 0),
      'approved_requests', coalesce(req_stats.approved_requests, 0),
      'rejected_requests', coalesce(req_stats.rejected_requests, 0),
      'revoked_requests', coalesce(req_stats.revoked_requests, 0)
    ) AS row_obj,
    u.created_at
    FROM auth.users u
    LEFT JOIN public.admin_users au ON au.user_id = u.id
    LEFT JOIN public.customer_profiles cp ON cp.user_id = u.id
    LEFT JOIN LATERAL (
      SELECT
        count(*)::bigint AS total_requests,
        count(*) FILTER (WHERE r.status = 'Pending')::bigint AS pending_requests,
        count(*) FILTER (WHERE r.status = 'Approved')::bigint AS approved_requests,
        count(*) FILTER (WHERE r.status = 'Rejected')::bigint AS rejected_requests,
        count(*) FILTER (WHERE r.status = 'Revoked')::bigint AS revoked_requests
      FROM public.mineral_location_access_requests r
      WHERE r.user_id = u.id
    ) req_stats ON true
  ) sub;

  RETURN jsonb_build_object(
    'success', true,
    'users', v_result
  );
END;
$$;

DROP FUNCTION IF EXISTS public.admin_manage_user(uuid, text, text, text);
DROP FUNCTION IF EXISTS public.admin_manage_user(uuid, text, text, text, text);
CREATE OR REPLACE FUNCTION public.admin_manage_user(
  p_target_user_id uuid,
  p_action text,
  p_full_name text DEFAULT NULL,
  p_mobile_number text DEFAULT NULL,
  p_reason text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, extensions
AS $$
DECLARE
  v_actor_id uuid := auth.uid();
  v_actor_role text;
  v_target auth.users%ROWTYPE;
  v_target_admin public.admin_users%ROWTYPE;
  v_clean_name text;
  v_clean_mobile text;
  v_clean_reason text;
BEGIN
  IF NOT public.is_admin() THEN
    RAISE EXCEPTION 'Unauthorized: Administrator privileges required';
  END IF;

  IF p_action NOT IN (
    'APPROVE_REGISTRATION',
    'REJECT_REGISTRATION',
    'CONFIRM_EMAIL',
    'SUSPEND',
    'UNSUSPEND',
    'GRANT_ADMIN',
    'REVOKE_ADMIN',
    'UPDATE_PROFILE',
    'DELETE_USER'
  ) THEN
    RETURN jsonb_build_object(
      'success', false,
      'message', 'Unsupported user management action.'
    );
  END IF;

  SELECT * INTO v_target
  FROM auth.users
  WHERE id = p_target_user_id;

  IF NOT FOUND THEN
    RETURN jsonb_build_object(
      'success', false,
      'message', 'Target user was not found.'
    );
  END IF;

  SELECT * INTO v_target_admin
  FROM public.admin_users
  WHERE user_id = p_target_user_id;

  SELECT role INTO v_actor_role
  FROM public.admin_users
  WHERE user_id = v_actor_id AND is_active = true
  LIMIT 1;

  IF p_action IN ('SUSPEND', 'REVOKE_ADMIN', 'DELETE_USER', 'REJECT_REGISTRATION')
     AND p_target_user_id = v_actor_id THEN
    RETURN jsonb_build_object(
      'success', false,
      'message', 'You cannot suspend, demote, reject, or delete your own administrator account.'
    );
  END IF;

  IF p_action IN ('SUSPEND', 'REVOKE_ADMIN', 'DELETE_USER')
     AND coalesce(v_target_admin.is_active, false)
     AND v_target_admin.role = 'super_admin'
     AND v_actor_role <> 'super_admin' THEN
    RETURN jsonb_build_object(
      'success', false,
      'message', 'Only a super administrator can modify another super administrator.'
    );
  END IF;

  v_clean_reason := nullif(trim(coalesce(p_reason, '')), '');

  IF p_action = 'APPROVE_REGISTRATION' THEN
    UPDATE auth.users
    SET email_confirmed_at = coalesce(email_confirmed_at, now()),
        updated_at = now()
    WHERE id = p_target_user_id;

    INSERT INTO public.customer_profiles (
      user_id, email, full_name, mobile_number, approval_status, approved_at, approved_by, rejection_reason
    )
    VALUES (
      p_target_user_id,
      coalesce(v_target.email, ''),
      coalesce(nullif(trim(coalesce(v_target.raw_user_meta_data->>'full_name', '')), ''), split_part(coalesce(v_target.email, ''), '@', 1)),
      trim(coalesce(v_target.raw_user_meta_data->>'mobile_number', '')),
      'Approved',
      now(),
      v_actor_id,
      NULL
    )
    ON CONFLICT (user_id) DO UPDATE
      SET approval_status = 'Approved',
          approved_at = now(),
          approved_by = v_actor_id,
          rejection_reason = NULL;

  ELSIF p_action = 'REJECT_REGISTRATION' THEN
    INSERT INTO public.customer_profiles (
      user_id, email, full_name, mobile_number, approval_status, rejected_at, rejected_by, rejection_reason
    )
    VALUES (
      p_target_user_id,
      coalesce(v_target.email, ''),
      coalesce(nullif(trim(coalesce(v_target.raw_user_meta_data->>'full_name', '')), ''), split_part(coalesce(v_target.email, ''), '@', 1)),
      trim(coalesce(v_target.raw_user_meta_data->>'mobile_number', '')),
      'Rejected',
      now(),
      v_actor_id,
      v_clean_reason
    )
    ON CONFLICT (user_id) DO UPDATE
      SET approval_status = 'Rejected',
          rejected_at = now(),
          rejected_by = v_actor_id,
          rejection_reason = v_clean_reason;

  ELSIF p_action = 'CONFIRM_EMAIL' THEN
    UPDATE auth.users
    SET email_confirmed_at = coalesce(email_confirmed_at, now()),
        updated_at = now()
    WHERE id = p_target_user_id;

  ELSIF p_action = 'SUSPEND' THEN
    UPDATE auth.users
    SET banned_until = '2099-12-31T23:59:59Z'::timestamptz,
        updated_at = now()
    WHERE id = p_target_user_id;

  ELSIF p_action = 'UNSUSPEND' THEN
    UPDATE auth.users
    SET banned_until = NULL,
        updated_at = now()
    WHERE id = p_target_user_id;

  ELSIF p_action = 'GRANT_ADMIN' THEN
    INSERT INTO public.admin_users (user_id, email, role, is_active)
    VALUES (p_target_user_id, coalesce(v_target.email, ''), 'admin', true)
    ON CONFLICT (user_id) DO UPDATE
      SET is_active = true,
          email = EXCLUDED.email,
          role = coalesce(nullif(public.admin_users.role, ''), 'admin');

  ELSIF p_action = 'REVOKE_ADMIN' THEN
    UPDATE public.admin_users
    SET is_active = false
    WHERE user_id = p_target_user_id;

  ELSIF p_action = 'UPDATE_PROFILE' THEN
    v_clean_name := trim(coalesce(p_full_name, ''));
    v_clean_mobile := trim(coalesce(p_mobile_number, ''));
    IF length(v_clean_name) < 2 THEN
      RETURN jsonb_build_object(
        'success', false,
        'message', 'Full name must be at least 2 characters.'
      );
    END IF;

    UPDATE auth.users
    SET raw_user_meta_data = coalesce(raw_user_meta_data, '{}'::jsonb) ||
          jsonb_build_object(
            'full_name', v_clean_name,
            'mobile_number', v_clean_mobile
          ),
        updated_at = now()
    WHERE id = p_target_user_id;

    UPDATE public.customer_profiles
    SET full_name = v_clean_name,
        mobile_number = v_clean_mobile
    WHERE user_id = p_target_user_id;

    UPDATE public.mineral_location_access_requests
    SET user_name = v_clean_name,
        mobile_number = nullif(v_clean_mobile, '')
    WHERE user_id = p_target_user_id;

  ELSIF p_action = 'DELETE_USER' THEN
    IF coalesce(v_target_admin.is_active, false) THEN
      RETURN jsonb_build_object(
        'success', false,
        'message', 'Revoke administrator privileges before deleting this user.'
      );
    END IF;

    DELETE FROM auth.users WHERE id = p_target_user_id;
  END IF;

  INSERT INTO public.admin_user_management_logs (
    actor_id, target_user_id, target_email, action, details
  )
  VALUES (
    v_actor_id,
    p_target_user_id,
    coalesce(v_target.email, ''),
    p_action,
    jsonb_build_object(
      'full_name', p_full_name,
      'mobile_number', p_mobile_number,
      'reason', v_clean_reason
    )
  );

  RETURN jsonb_build_object(
    'success', true,
    'action', p_action,
    'target_user_id', p_target_user_id,
    'message', 'User account updated successfully.'
  );
END;
$$;

-- -----------------------------------------------------------------------------
-- 10. Execute Grants & Realtime Publication
-- -----------------------------------------------------------------------------
REVOKE ALL ON FUNCTION public.is_approved_customer() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.is_approved_customer() TO authenticated;

REVOKE ALL ON FUNCTION public.get_my_account_status() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_my_account_status() TO anon, authenticated;

REVOKE ALL ON FUNCTION public.verify_customer_passkey(text, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.verify_customer_passkey(text, uuid) TO authenticated;

REVOKE ALL ON FUNCTION public.submit_location_access_request(text, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.submit_location_access_request(text, text, text) TO authenticated;

REVOKE ALL ON FUNCTION public.submit_multi_mineral_location_requests(text, text[], text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.submit_multi_mineral_location_requests(text, text[], text, text) TO authenticated;

REVOKE ALL ON FUNCTION public.get_location_access_and_coordinates(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_location_access_and_coordinates(text) TO anon, authenticated;

REVOKE ALL ON FUNCTION public.admin_list_users() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_list_users() TO authenticated;

REVOKE ALL ON FUNCTION public.admin_manage_user(uuid, text, text, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_manage_user(uuid, text, text, text, text) TO authenticated;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_publication_tables
    WHERE pubname = 'supabase_realtime' AND schemaname = 'public' AND tablename = 'customer_profiles'
  ) THEN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.customer_profiles;
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM pg_publication_tables
    WHERE pubname = 'supabase_realtime' AND schemaname = 'public' AND tablename = 'email_notification_logs'
  ) THEN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.email_notification_logs;
  END IF;
END $$;

GRANT ALL ON ALL TABLES IN SCHEMA public TO service_role;
GRANT ALL ON ALL SEQUENCES IN SCHEMA public TO service_role;

NOTIFY pgrst, 'reload schema';
