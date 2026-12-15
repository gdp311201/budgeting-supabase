-- ============================================================
-- 15_SECURITY_HARDENING.sql
-- P0: Restrict profile updates to user-editable columns only.
--
-- The production database already has the
-- protect_profile_privileged_columns() trigger as defense in depth.
-- This migration adds least-privilege column grants so authenticated
-- clients cannot even submit UPDATEs to subscription/admin columns.
--
-- Apply only after reviewing this migration and validating it in staging.
-- ============================================================

begin;

-- Remove broad table-level UPDATE grants (including anon).
revoke update on table public.profiles from public, anon, authenticated;

-- Re-enable only fields the signed-in user is allowed to customize.
-- Privileged fields intentionally excluded:
-- id, email, is_admin, tier, is_premium, tier_expires_at,
-- trial_started_at, subscription_note, created_at.
grant update (
  full_name,
  app_name,
  icon_name,
  icon_url,
  wallpaper_url,
  palette,
  glass_settings,
  selected_theme_id,
  selected_mascot_id
) on table public.profiles to authenticated;

-- Fail the migration if the resulting privileges are not as intended.
do $$
begin
  if has_column_privilege('authenticated', 'public.profiles', 'is_admin', 'UPDATE')
     or has_column_privilege('authenticated', 'public.profiles', 'tier', 'UPDATE')
     or has_column_privilege('authenticated', 'public.profiles', 'is_premium', 'UPDATE')
     or has_column_privilege('authenticated', 'public.profiles', 'tier_expires_at', 'UPDATE')
     or has_column_privilege('authenticated', 'public.profiles', 'trial_started_at', 'UPDATE')
     or has_column_privilege('authenticated', 'public.profiles', 'subscription_note', 'UPDATE')
     or has_column_privilege('authenticated', 'public.profiles', 'email', 'UPDATE')
     or has_column_privilege('anon', 'public.profiles', 'is_admin', 'UPDATE')
  then
    raise exception 'Profile privilege hardening failed: privileged UPDATE grant still exists';
  end if;

  if not has_column_privilege('authenticated', 'public.profiles', 'full_name', 'UPDATE')
     or not has_column_privilege('authenticated', 'public.profiles', 'selected_theme_id', 'UPDATE')
     or not has_column_privilege('authenticated', 'public.profiles', 'selected_mascot_id', 'UPDATE')
  then
    raise exception 'Profile privilege hardening failed: expected user-editable UPDATE grant is missing';
  end if;
end;
$$;

commit;
