-- ============================================================
-- 15_SECURITY_HARDENING.sql
-- P0: Least-privilege access to profile records.
--
-- Profile creation is handled by the SECURITY DEFINER auth.users
-- trigger handle_new_user(). Browser clients only need SELECT and
-- narrowly scoped UPDATE access to user-customizable fields.
-- ============================================================

begin;

-- Remove table-level privileges from all client-facing roles,
-- including any inherited PUBLIC grants.
revoke all privileges on table public.profiles from public, anon, authenticated;

-- Authenticated users can read profiles allowed by RLS.
grant select on table public.profiles to authenticated;

-- Only allow changes to presentation/personalization fields.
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

-- Fail closed if any broad table privilege remains or if expected
-- user-editable columns are not writable.
do $$
begin
  if has_table_privilege('authenticated', 'public.profiles', 'INSERT')
     or has_table_privilege('authenticated', 'public.profiles', 'UPDATE')
     or has_table_privilege('authenticated', 'public.profiles', 'DELETE')
     or has_table_privilege('authenticated', 'public.profiles', 'TRUNCATE')
     or has_table_privilege('anon', 'public.profiles', 'SELECT')
     or has_table_privilege('anon', 'public.profiles', 'INSERT')
     or has_table_privilege('anon', 'public.profiles', 'UPDATE')
     or has_table_privilege('anon', 'public.profiles', 'DELETE')
     or has_table_privilege('anon', 'public.profiles', 'TRUNCATE')
  then
    raise exception 'Profile hardening failed: unexpected broad table privilege remains';
  end if;

  if has_column_privilege('authenticated', 'public.profiles', 'id', 'UPDATE')
     or has_column_privilege('authenticated', 'public.profiles', 'email', 'UPDATE')
     or has_column_privilege('authenticated', 'public.profiles', 'is_admin', 'UPDATE')
     or has_column_privilege('authenticated', 'public.profiles', 'tier', 'UPDATE')
     or has_column_privilege('authenticated', 'public.profiles', 'is_premium', 'UPDATE')
     or has_column_privilege('authenticated', 'public.profiles', 'tier_expires_at', 'UPDATE')
     or has_column_privilege('authenticated', 'public.profiles', 'trial_started_at', 'UPDATE')
     or has_column_privilege('authenticated', 'public.profiles', 'subscription_note', 'UPDATE')
     or has_column_privilege('authenticated', 'public.profiles', 'created_at', 'UPDATE')
  then
    raise exception 'Profile hardening failed: privileged UPDATE grant still exists';
  end if;

  if not has_column_privilege('authenticated', 'public.profiles', 'full_name', 'UPDATE')
     or not has_column_privilege('authenticated', 'public.profiles', 'app_name', 'UPDATE')
     or not has_column_privilege('authenticated', 'public.profiles', 'icon_name', 'UPDATE')
     or not has_column_privilege('authenticated', 'public.profiles', 'icon_url', 'UPDATE')
     or not has_column_privilege('authenticated', 'public.profiles', 'wallpaper_url', 'UPDATE')
     or not has_column_privilege('authenticated', 'public.profiles', 'palette', 'UPDATE')
     or not has_column_privilege('authenticated', 'public.profiles', 'glass_settings', 'UPDATE')
     or not has_column_privilege('authenticated', 'public.profiles', 'selected_theme_id', 'UPDATE')
     or not has_column_privilege('authenticated', 'public.profiles', 'selected_mascot_id', 'UPDATE')
  then
    raise exception 'Profile hardening failed: expected user-editable UPDATE grant is missing';
  end if;
end;
$$;

commit;
