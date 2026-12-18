-- Officers can submit applications and correct their own new registrations.
-- Approval, disbursement, loan balances, schedules and repayments remain with
-- authorized managers, admins, cashiers and server-side payment workflows.
begin;

create or replace function public.nyilora_is_officer_only()
returns boolean language plpgsql stable security definer set search_path=public as $$
declare v_actor public.loan_staff; v_roles text[];
begin
  v_actor:=public.nyilora_current_staff();
  v_roles:=regexp_split_to_array(lower(coalesce(v_actor.role,'')),'\s*,\s*');
  return coalesce('loan_officer'=any(v_roles) and
    not 'admin'=any(v_roles) and not 'branch_manager'=any(v_roles),false);
end
$$;
revoke all on function public.nyilora_is_officer_only() from public,anon;
grant execute on function public.nyilora_is_officer_only() to authenticated;

drop policy if exists nyilora_officer_application_insert_guard on public.loan_applications;
create policy nyilora_officer_application_insert_guard on public.loan_applications
  as restrictive for insert to authenticated
  with check (not public.nyilora_is_officer_only() or status='submitted');
drop policy if exists nyilora_officer_application_update_guard on public.loan_applications;
create policy nyilora_officer_application_update_guard on public.loan_applications
  as restrictive for update to authenticated
  using (not public.nyilora_is_officer_only() or status='submitted')
  with check (not public.nyilora_is_officer_only() or status='submitted');

drop policy if exists nyilora_officer_loan_insert_guard on public.loans;
create policy nyilora_officer_loan_insert_guard on public.loans
  as restrictive for insert to authenticated
  with check (not public.nyilora_is_officer_only());
drop policy if exists nyilora_officer_loan_update_guard on public.loans;
create policy nyilora_officer_loan_update_guard on public.loans
  as restrictive for update to authenticated
  using (not public.nyilora_is_officer_only())
  with check (not public.nyilora_is_officer_only());

drop policy if exists nyilora_officer_schedule_insert_guard on public.loan_schedules;
create policy nyilora_officer_schedule_insert_guard on public.loan_schedules
  as restrictive for insert to authenticated
  with check (not public.nyilora_is_officer_only());
drop policy if exists nyilora_officer_schedule_update_guard on public.loan_schedules;
create policy nyilora_officer_schedule_update_guard on public.loan_schedules
  as restrictive for update to authenticated
  using (not public.nyilora_is_officer_only())
  with check (not public.nyilora_is_officer_only());

drop policy if exists nyilora_officer_repayment_insert_guard on public.loan_repayments;
create policy nyilora_officer_repayment_insert_guard on public.loan_repayments
  as restrictive for insert to authenticated
  with check (not public.nyilora_is_officer_only());

create or replace function public.nyilora_guard_officer_client_update()
returns trigger language plpgsql security definer set search_path=public as $$
declare
  v_actor public.loan_staff;
  v_editable text[] := array['full_name','id_number','phone','alternative_phone',
    'email','gender','occupation','monthly_income','address','dob',
    'next_of_kin_name','next_of_kin_phone','next_of_kin_relation',
    'guarantor_name','guarantor_phone','guarantor_id_number'];
  v_profile_changed boolean;
begin
  if auth.uid() is null or not public.nyilora_is_officer_only() then return new; end if;
  v_actor:=public.nyilora_current_staff();
  if v_actor.id is null then raise exception 'Active staff login required'; end if;
  if (to_jsonb(new)-(v_editable||array['photo_path','updated_at']))
       is distinct from (to_jsonb(old)-(v_editable||array['photo_path','updated_at'])) then
    raise exception 'Loan officers cannot change financial, ownership or system fields';
  end if;
  if new.photo_path is distinct from old.photo_path and
    (old.photo_path is not null or new.photo_path is null
      or new.business_id<>v_actor.business_id or new.branch_id<>v_actor.branch_id
      or new.loan_officer_id<>v_actor.id) then
    raise exception 'Loan officers may upload a profile photo once to their own client';
  end if;
  v_profile_changed:=(to_jsonb(new)-array['photo_path','updated_at'])
    is distinct from (to_jsonb(old)-array['photo_path','updated_at']);
  if v_profile_changed then
    if old.business_id<>v_actor.business_id or old.branch_id<>v_actor.branch_id
      or old.created_by is distinct from v_actor.id
      or old.loan_officer_id is distinct from v_actor.id
      or exists(select 1 from public.loan_applications a
        where a.business_id=old.business_id and a.client_id=old.id)
      or exists(select 1 from public.loans l
        where l.business_id=old.business_id and l.client_id=old.id) then
      raise exception 'A manager must correct this client after an application or loan exists';
    end if;
  end if;
  return new;
end $$;
revoke all on function public.nyilora_guard_officer_client_update() from public,anon,authenticated;
drop trigger if exists nyilora_guard_officer_client_update on public.loan_clients;
create trigger nyilora_guard_officer_client_update
  before update on public.loan_clients for each row
  execute function public.nyilora_guard_officer_client_update();

commit;

select
  to_regprocedure('public.nyilora_is_officer_only()') is not null
    as officer_role_check_ready,
  exists(select 1 from pg_trigger where tgrelid='public.loan_clients'::regclass
    and tgname='nyilora_guard_officer_client_update' and not tgisinternal)
    as client_edit_guard_ready,
  count(*) filter (where policyname like 'nyilora_officer_%_guard'
    and permissive='RESTRICTIVE') as restrictive_write_policies
from pg_policies where schemaname='public';
