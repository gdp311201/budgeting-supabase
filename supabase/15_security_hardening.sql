-- ============================================================
-- 15_SECURITY_HARDENING.sql
-- P0: Restrict direct client writes to privileged profile columns.
--
-- Production already has protect_profile_privileged_columns()
-- as defense in depth. This migration adds least-privilege grants.
--
-- New profiles are created by the SECURITY DEFINER auth.users trigger
-- handle_new_user(); clients must not insert/delete profile records.
--
-- Review and validate in staging before production application.
-- ============================================================

begin;

-- Remove broad write grants (including anon).
revoke insert, update, delete on table public.profiles from public, anon, authenticated;

-- Re-enable only user-editable profile fields.
-- Excluded: id, email, is_admin, tier, is_premium, tier_expires_at,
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

-- Fail closed if write privileges are broader or narrower than intended.
do $$
begin
  if has_table_privilege('authenticated', 'public.profiles', 'INSERT')
     or has_table_privilege('authenticated', 'public.profiles', 'DELETE')
     or has_table_privilege('anon', 'public.profiles', 'INSERT')
     or has_table_privilege('anon', 'public.profiles', 'UPDATE')
     or has_table_privilege('anon', 'public.profiles', 'DELETE')
  then
    raise exception 'Profile hardening failed: unexpected INSERT/UPDATE/DELETE table grant remains';
  end if;

  if has_column_privilege('authenticated', 'public.profiles', 'is_admin', 'UPDATE')
     or has_column_privilege('authenticated', 'public.profiles', 'tier', 'UPDATE')
     or has_column_privilege('authenticated', 'public.profiles', 'is_premium', 'UPDATE')
     or has_column_privilege('authenticated', 'public.profiles', 'tier_expires_at', 'UPDATE')
     or has_column_privilege('authenticated', 'public.profiles', 'trial_started_at', 'UPDATE')
     or has_column_privilege('authenticated', 'public.profiles', 'subscription_note', 'UPDATE')
     or has_column_privilege('authenticated', 'public.profiles', 'email', 'UPDATE')
  then
    raise exception 'Profile hardening failed: privileged UPDATE grant still exists';
  end if;

  if not has_column_privilege('authenticated', 'public.profiles', 'full_name', 'UPDATE')
     or not has_column_privilege('authenticated', 'public.profiles', 'selected_theme_id', 'UPDATE')
     or not has_column_privilege('authenticated', 'public.profiles', 'selected_mascot_id', 'UPDATE')
  then
    raise exception 'Profile hardening failed: expected user-editable UPDATE grant is missing';
  end if;
end;
$$;

commit;
