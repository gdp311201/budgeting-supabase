-- ============================================================
-- 16_COUPLE_ACCESS_HARDENING.sql
-- P0: Make Couple Budgeting authorization authoritative in Postgres.
--
-- Intended behavior:
--   * Users always access their own budgeting records.
--   * A paired user gets full CRUD access only while BOTH directions
--     of the relationship are active and BOTH accounts remain eligible.
--   * No client may directly create/activate/edit/delete a pairing row.
--   * Pair lifecycle is managed only through authenticated RPC functions.
--
-- Apply only after review and staging validation.
-- ============================================================

begin;

-- Remove the default broad anon grants across the public API surface.
-- Public system settings are the only intentionally anonymous table read.
revoke all privileges on all tables in schema public from anon;
grant select on table public.system_settings to anon;
revoke all privileges on all sequences in schema public from anon;

-- Fail closed rather than silently removing access if legacy data is
-- already inconsistent. Current live inspection found no such rows.
do $$
declare
  v_orphaned_active bigint;
begin
  select count(*) into v_orphaned_active
  from public.shared_access sa
  where sa.status = 'active'
    and not exists (
      select 1
      from public.shared_access reverse_sa
      where reverse_sa.owner_user_id = sa.shared_with_user_id
        and reverse_sa.shared_with_user_id = sa.owner_user_id
        and reverse_sa.status = 'active'
    );

  if v_orphaned_active > 0 then
    raise exception
      'Couple hardening aborted: % active shared_access row(s) have no active reverse relationship',
      v_orphaned_active;
  end if;
end;
$$;

-- One authoritative authorization function for direct table access and RPCs.
-- Self-access remains available regardless of subscription tier.
-- Partner access requires reciprocal active rows and eligible tiers.
create or replace function public.can_user_access(p_owner_id uuid)
returns boolean
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $function$
declare
  v_caller_id uuid := auth.uid();
  v_caller_tier text;
  v_owner_tier text;
begin
  if v_caller_id is null or p_owner_id is null then
    return false;
  end if;

  if p_owner_id = v_caller_id then
    return true;
  end if;

  if not exists (
    select 1
    from public.shared_access sa
    where sa.owner_user_id = p_owner_id
      and sa.shared_with_user_id = v_caller_id
      and sa.status = 'active'
      and exists (
        select 1
        from public.shared_access reverse_sa
        where reverse_sa.owner_user_id = v_caller_id
          and reverse_sa.shared_with_user_id = p_owner_id
          and reverse_sa.status = 'active'
      )
  ) then
    return false;
  end if;

  v_caller_tier := public.get_current_tier(v_caller_id);
  v_owner_tier := public.get_current_tier(p_owner_id);

  return v_caller_tier in ('admin', 'vip', 'premium', 'trial')
     and v_owner_tier in ('admin', 'vip', 'premium', 'trial');
end;
$function$;

revoke all on function public.can_user_access(uuid) from public, anon;
grant execute on function public.can_user_access(uuid) to authenticated;

-- shared_access is readable by the two involved users, but all writes must
-- go through SECURITY DEFINER pairing RPCs that validate consent and state.
revoke all privileges on table public.shared_access from public, anon, authenticated;
grant select on table public.shared_access to authenticated;

drop policy if exists "Shared access: owner insert" on public.shared_access;
drop policy if exists "Shared access: owner update" on public.shared_access;
drop policy if exists "Shared access: owner delete" on public.shared_access;

drop policy if exists "Shared access: select involved" on public.shared_access;
create policy "Shared access: select involved"
on public.shared_access
for select
to authenticated
using (
  auth.uid() = owner_user_id
  or auth.uid() = shared_with_user_id
);

-- Rebuild profile policies using the authoritative pairing predicate.
drop policy if exists "Profiles are insertable by owner" on public.profiles;
drop policy if exists "Profiles are updatable by owner" on public.profiles;
drop policy if exists "Profiles are viewable by owner or shared" on public.profiles;

create policy "Profiles are viewable by owner"
on public.profiles
for select
to authenticated
using (id = auth.uid());

create policy "Profiles are updatable by owner"
on public.profiles
for update
to authenticated
using (id = auth.uid())
with check (id = auth.uid());

-- Accounts: owner or valid active partner gets full CRUD, while protected
-- system accounts remain non-deletable.
drop policy if exists "Accounts: select own or shared" on public.accounts;
drop policy if exists "Accounts: insert own or shared" on public.accounts;
drop policy if exists "Accounts: update own or shared" on public.accounts;
drop policy if exists "Accounts: delete own or shared (non-protected)" on public.accounts;

create policy "Accounts: select own or active partner"
on public.accounts for select to authenticated
using (public.can_user_access(user_id));

create policy "Accounts: insert own or active partner"
on public.accounts for insert to authenticated
with check (public.can_user_access(user_id));

create policy "Accounts: update own or active partner"
on public.accounts for update to authenticated
using (public.can_user_access(user_id))
with check (public.can_user_access(user_id));

create policy "Accounts: delete own or active partner (non-protected)"
on public.accounts for delete to authenticated
using (is_protected = false and public.can_user_access(user_id));

-- Categories: preserve the existing protection for built-in categories.
drop policy if exists "Categories: select own or shared" on public.categories;
drop policy if exists "Categories: insert own or shared" on public.categories;
drop policy if exists "Categories: update own or shared" on public.categories;
drop policy if exists "Categories: delete own or shared (custom only)" on public.categories;

create policy "Categories: select own or active partner"
on public.categories for select to authenticated
using (public.can_user_access(user_id));

create policy "Categories: insert own or active partner"
on public.categories for insert to authenticated
with check (public.can_user_access(user_id));

create policy "Categories: update own or active partner"
on public.categories for update to authenticated
using (public.can_user_access(user_id))
with check (public.can_user_access(user_id));

create policy "Categories: delete own or active partner (custom only)"
on public.categories for delete to authenticated
using (sort_order > 12 and public.can_user_access(user_id));

-- Subcategories: preserve the existing custom-only delete rule.
drop policy if exists "Subcategories: select own or shared" on public.subcategories;
drop policy if exists "Subcategories: insert own or shared" on public.subcategories;
drop policy if exists "Subcategories: update own or shared" on public.subcategories;
drop policy if exists "Subcategories: delete own or shared (custom only)" on public.subcategories;

create policy "Subcategories: select own or active partner"
on public.subcategories for select to authenticated
using (public.can_user_access(user_id));

create policy "Subcategories: insert own or active partner"
on public.subcategories for insert to authenticated
with check (public.can_user_access(user_id));

create policy "Subcategories: update own or active partner"
on public.subcategories for update to authenticated
using (public.can_user_access(user_id))
with check (public.can_user_access(user_id));

create policy "Subcategories: delete own or active partner (custom only)"
on public.subcategories for delete to authenticated
using (is_custom = true and public.can_user_access(user_id));

-- Budgets: owner or valid active partner gets full CRUD.
drop policy if exists "Budgets: select own or shared" on public.budgets;
drop policy if exists "Budgets: insert own or shared" on public.budgets;
drop policy if exists "Budgets: update own or shared" on public.budgets;
drop policy if exists "Budgets: delete own or shared" on public.budgets;

create policy "Budgets: select own or active partner"
on public.budgets for select to authenticated
using (public.can_user_access(user_id));

create policy "Budgets: insert own or active partner"
on public.budgets for insert to authenticated
with check (public.can_user_access(user_id));

create policy "Budgets: update own or active partner"
on public.budgets for update to authenticated
using (public.can_user_access(user_id))
with check (public.can_user_access(user_id));

create policy "Budgets: delete own or active partner"
on public.budgets for delete to authenticated
using (public.can_user_access(user_id));

-- Transactions: owner or valid active partner gets full CRUD.
drop policy if exists "Transactions: select own or shared" on public.transactions;
drop policy if exists "Transactions: insert own or shared" on public.transactions;
drop policy if exists "Transactions: update own or shared" on public.transactions;
drop policy if exists "Transactions: delete own or shared" on public.transactions;

create policy "Transactions: select own or active partner"
on public.transactions for select to authenticated
using (public.can_user_access(user_id));

create policy "Transactions: insert own or active partner"
on public.transactions for insert to authenticated
with check (public.can_user_access(user_id));

create policy "Transactions: update own or active partner"
on public.transactions for update to authenticated
using (public.can_user_access(user_id))
with check (public.can_user_access(user_id));

create policy "Transactions: delete own or active partner"
on public.transactions for delete to authenticated
using (public.can_user_access(user_id));

-- Ownership is an authorization boundary. A partner may edit a record
-- belonging to the other partner, but cannot transfer that record to a
-- different user by changing its user_id.
create or replace function public.prevent_budget_owner_change()
returns trigger
language plpgsql
set search_path = pg_catalog, public
as $function$
begin
  if current_user in ('authenticated', 'anon')
     and (to_jsonb(new) ->> 'user_id') is distinct from (to_jsonb(old) ->> 'user_id')
  then
    raise exception 'Record ownership cannot be changed by a client'
      using errcode = '42501';
  end if;

  return new;
end;
$function$;

drop trigger if exists trg_prevent_user_id_change on public.accounts;
create trigger trg_prevent_user_id_change
before update of user_id on public.accounts
for each row execute function public.prevent_budget_owner_change();

drop trigger if exists trg_prevent_user_id_change on public.categories;
create trigger trg_prevent_user_id_change
before update of user_id on public.categories
for each row execute function public.prevent_budget_owner_change();

drop trigger if exists trg_prevent_user_id_change on public.subcategories;
create trigger trg_prevent_user_id_change
before update of user_id on public.subcategories
for each row execute function public.prevent_budget_owner_change();

drop trigger if exists trg_prevent_user_id_change on public.budgets;
create trigger trg_prevent_user_id_change
before update of user_id on public.budgets
for each row execute function public.prevent_budget_owner_change();

drop trigger if exists trg_prevent_user_id_change on public.transactions;
create trigger trg_prevent_user_id_change
before update of user_id on public.transactions
for each row execute function public.prevent_budget_owner_change();

-- Assertions: clients cannot mutate the pairing registry directly, and the
-- authorization helper is callable by authenticated RLS policies.
do $$
begin
  if has_table_privilege('anon', 'public.shared_access', 'SELECT')
     or has_table_privilege('anon', 'public.shared_access', 'INSERT')
     or has_table_privilege('anon', 'public.shared_access', 'UPDATE')
     or has_table_privilege('anon', 'public.shared_access', 'DELETE')
     or has_table_privilege('authenticated', 'public.shared_access', 'INSERT')
     or has_table_privilege('authenticated', 'public.shared_access', 'UPDATE')
     or has_table_privilege('authenticated', 'public.shared_access', 'DELETE')
  then
    raise exception 'Couple hardening failed: direct shared_access privileges remain';
  end if;

  if not has_table_privilege('authenticated', 'public.shared_access', 'SELECT')
     or not has_function_privilege('authenticated', 'public.can_user_access(uuid)', 'EXECUTE')
  then
    raise exception 'Couple hardening failed: required read/helper privilege is missing';
  end if;
end;
$$;

commit;
