-- =============================================================================
-- 009_admin_delete_mineral_request.sql
-- Allows verified administrators to permanently delete a mineral location
-- access request from `mineral_location_access_requests`, revoke any linked
-- passkey & active coordinate sessions, and record a `REQUEST_DELETED` audit
-- entry in `mineral_location_access_logs`.
-- =============================================================================

-- 1. Extend audit log action CHECK constraint to allow REQUEST_DELETED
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
      'RATE_LIMITED'
    )
  );

-- 2. Admin RPC to permanently delete a mineral location access request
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
  v_remaining_count int := 0;
  v_mineral_still_covered boolean := false;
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

  -- Record audit entry before deleting (ON DELETE SET NULL preserves log row)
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
    v_req.mineral_key,
    v_req.location_key,
    'REQUEST_DELETED',
    auth.uid(),
    jsonb_build_object(
      'deleted_request_id', v_req.id,
      'previous_status', v_req.status,
      'location_name', v_req.location_name,
      'passkey_id', v_req.passkey_id
    )
  );

  -- Permanently delete the request row
  DELETE FROM public.mineral_location_access_requests
  WHERE id = p_request_id;

  -- If the request had an associated passkey, revoke it or trim the mineral
  IF v_req.passkey_id IS NOT NULL THEN
    SELECT count(*)
    INTO v_remaining_count
    FROM public.mineral_location_access_requests r2
    WHERE r2.passkey_id = v_req.passkey_id
      AND r2.status = 'Approved';

    IF v_remaining_count = 0 THEN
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
      SELECT EXISTS (
        SELECT 1
        FROM public.mineral_location_access_requests r3
        WHERE r3.passkey_id = v_req.passkey_id
          AND r3.status = 'Approved'
          AND lower(r3.mineral_key) = lower(v_req.mineral_key)
      )
      INTO v_mineral_still_covered;

      IF NOT v_mineral_still_covered THEN
        DELETE FROM public.mineral_passkey_minerals
        WHERE passkey_id = v_req.passkey_id
          AND lower(mineral_key) = lower(v_req.mineral_key);

        UPDATE public.mineral_access_sessions
        SET mineral_keys = array_remove(mineral_keys, v_req.mineral_key)
        WHERE passkey_id = v_req.passkey_id
          AND revoked_at IS NULL;
      END IF;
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
