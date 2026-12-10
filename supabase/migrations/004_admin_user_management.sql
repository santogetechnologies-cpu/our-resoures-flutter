-- =============================================================================
-- Migration: 004_admin_user_management.sql
-- Description: Admin Panel User Management Dashboard Backend (RLS + Security Definer RPCs)
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. Admin User Management Audit Log Table
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.admin_user_management_logs (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  actor_id uuid NULL REFERENCES auth.users(id) ON DELETE SET NULL,
  target_user_id uuid NULL,
  target_email text NOT NULL DEFAULT '',
  action text NOT NULL CHECK (
    action IN (
      'CONFIRM_EMAIL',
      'SUSPEND',
      'UNSUSPEND',
      'GRANT_ADMIN',
      'REVOKE_ADMIN',
      'UPDATE_PROFILE',
      'DELETE_USER'
    )
  ),
  details jsonb NOT NULL DEFAULT '{}'::jsonb,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_admin_user_mgmt_logs_created_at
  ON public.admin_user_management_logs (created_at DESC);

ALTER TABLE public.admin_user_management_logs ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON TABLE public.admin_user_management_logs FROM PUBLIC, anon;
GRANT SELECT ON TABLE public.admin_user_management_logs TO authenticated;

DROP POLICY IF EXISTS "Only admins can read admin_user_management_logs"
  ON public.admin_user_management_logs;
CREATE POLICY "Only admins can read admin_user_management_logs"
  ON public.admin_user_management_logs
  FOR SELECT
  TO authenticated
  USING (public.is_admin());

-- -----------------------------------------------------------------------------
-- 2. RPC: List All Registered Users & Aggregate Request Stats (Admin Only)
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
        nullif(trim(coalesce(u.raw_user_meta_data->>'full_name', '')), ''),
        split_part(coalesce(u.email, ''), '@', 1)
      ),
      'mobile_number', coalesce(trim(coalesce(u.raw_user_meta_data->>'mobile_number', '')), ''),
      'is_admin', coalesce(au.is_active, false),
      'admin_role', CASE WHEN coalesce(au.is_active, false) THEN au.role ELSE NULL END,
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

-- -----------------------------------------------------------------------------
-- 3. RPC: Admin Manage User Account (Confirm, Suspend/Unsuspend, Role, Profile, Delete)
-- -----------------------------------------------------------------------------
DROP FUNCTION IF EXISTS public.admin_manage_user(uuid, text, text, text);
CREATE OR REPLACE FUNCTION public.admin_manage_user(
  p_target_user_id uuid,
  p_action text,
  p_full_name text DEFAULT NULL,
  p_mobile_number text DEFAULT NULL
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
BEGIN
  IF NOT public.is_admin() THEN
    RAISE EXCEPTION 'Unauthorized: Administrator privileges required';
  END IF;

  IF p_action NOT IN (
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

  IF p_action IN ('SUSPEND', 'REVOKE_ADMIN', 'DELETE_USER') AND p_target_user_id = v_actor_id THEN
    RETURN jsonb_build_object(
      'success', false,
      'message', 'You cannot suspend, demote, or delete your own administrator account.'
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

  IF p_action = 'CONFIRM_EMAIL' THEN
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
    actor_id,
    target_user_id,
    target_email,
    action,
    details
  )
  VALUES (
    v_actor_id,
    p_target_user_id,
    coalesce(v_target.email, ''),
    p_action,
    jsonb_build_object(
      'full_name', p_full_name,
      'mobile_number', p_mobile_number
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

REVOKE ALL ON FUNCTION public.admin_list_users() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_list_users() TO authenticated;

REVOKE ALL ON FUNCTION public.admin_manage_user(uuid, text, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_manage_user(uuid, text, text, text) TO authenticated;
