-- Use the saved grace period for automatic rollovers, for every Nyilora company.
-- Product grace > 0 overrides company grace; product 0 uses the company default.
-- Waived historical rollovers remain as an audit marker and are not charged again.
begin;
create or replace function public.nyilora_apply_my_rollover_penalties()
returns jsonb language plpgsql security definer set search_path=public as $$
declare
  v_actor public.loan_staff;
  v_loan public.loans;
  v_today date;
  v_pct numeric;
  v_penalty numeric(16,2);
  v_new_balance numeric(16,2);
  v_first numeric(16,2);
  v_last numeric(16,2);
  v_base integer;
  v_new integer:=0;
  v_arrears integer:=0;
begin
  v_actor:=public.nyilora_current_staff();
  if v_actor.id is null or not (public.nyilora_has_role('admin')
    or public.nyilora_has_role('branch_manager') or public.nyilora_has_role('loan_officer')) then
    raise exception 'Active Nyilora staff account required' using errcode='42501';
  end if;
  v_today:=(now() at time zone 'Africa/Nairobi')::date;
  select coalesce(nullif(default_late_penalty_pct,0),15) into v_pct
    from public.loan_settings where business_id=v_actor.business_id;
  v_pct:=coalesce(v_pct,15);
  if v_pct<=0 or v_pct>100 then raise exception 'Invalid rollover penalty percentage'; end if;

  for v_loan in
    select l.* from public.loans l
    left join public.loan_products p on p.id=l.product_id and p.business_id=l.business_id
    left join public.loan_settings st on st.business_id=l.business_id
    where l.business_id=v_actor.business_id and l.status='active'
      and l.maturity_date is not null
      and v_today > l.maturity_date
        + greatest(0,coalesce(nullif(p.grace_period_days,0),st.default_grace_period,0))
      and l.outstanding_balance>0
      and (public.nyilora_has_role('admin') or public.nyilora_has_role('branch_manager')
        or l.loan_officer_id=v_actor.id)
    order by l.id for update of l
  loop
    -- A waived rollover is a recorded correction. Do not recreate its penalty.
    if exists(select 1 from public.loan_penalties p where p.loan_id=v_loan.id
      and p.business_id=v_loan.business_id and p.is_waived
      and lower(coalesce(p.reason,'')) like '%rollover%') then
      update public.loans set arrears_amount=least(outstanding_balance,round(v_loan.outstanding_balance,2)),
        overdue_days=greatest(0,v_today-v_loan.maturity_date),updated_at=now()
      where id=v_loan.id and business_id=v_loan.business_id;
      v_arrears:=v_arrears+1;
      continue;
    end if;
    if v_loan.rollover_applied or exists(select 1 from public.loan_penalties p
      where p.loan_id=v_loan.id and p.business_id=v_loan.business_id
        and lower(coalesce(p.reason,'')) like '%rollover%') then
      update public.loans set rollover_applied=true,
        arrears_amount=least(outstanding_balance,round(v_loan.outstanding_balance,2)),
        overdue_days=greatest(0,v_today-v_loan.maturity_date),updated_at=now()
      where id=v_loan.id and business_id=v_loan.business_id;
      v_arrears:=v_arrears+1;
      continue;
    end if;
    v_penalty:=round(v_loan.outstanding_balance*v_pct/100,2);
    if v_penalty<=0 then continue; end if;
    v_new_balance:=round(v_loan.outstanding_balance+v_penalty,2);
    v_first:=round(v_new_balance/3,2);
    v_last:=round(v_new_balance-2*v_first,2);
    select coalesce(max(installment_no),0) into v_base from public.loan_schedules
      where loan_id=v_loan.id and business_id=v_loan.business_id;
    insert into public.loan_penalties(business_id,branch_id,loan_id,penalty_amount,date_charged,reason)
    values(v_loan.business_id,v_loan.branch_id,v_loan.id,v_penalty,v_today,
      'Rollover Penalty ('||v_pct||'%) - '||v_today);
    insert into public.nyilora_charges(business_id,branch_id,client_id,loan_id,charge_type,
      description,amount,source,charge_date,created_by)
    values(v_loan.business_id,v_loan.branch_id,v_loan.client_id,v_loan.id,'penalty',
      'One-time rollover penalty for loan '||v_loan.loan_no,
      v_penalty,'system',v_today,v_actor.id);
    update public.loan_schedules set status='superseded',updated_at=now()
      where business_id=v_loan.business_id and loan_id=v_loan.id
        and status in ('pending','partial','overdue');
    insert into public.loan_schedules(business_id,branch_id,loan_id,installment_no,due_date,
      principal_due,interest_due,total_due,status)
    values
      (v_loan.business_id,v_loan.branch_id,v_loan.id,v_base+1,v_today+7,v_first,0,v_first,'pending'),
      (v_loan.business_id,v_loan.branch_id,v_loan.id,v_base+2,v_today+14,v_first,0,v_first,'pending'),
      (v_loan.business_id,v_loan.branch_id,v_loan.id,v_base+3,v_today+21,v_last,0,v_last,'pending');
    update public.loans set outstanding_balance=v_new_balance,
      total_payable=round(total_payable+v_penalty,2),weekly_installment=v_first,
      maturity_date=v_today+21,arrears_amount=0,overdue_days=0,
      rollover_applied=true,penalty_applied=true,updated_at=now()
    where id=v_loan.id and business_id=v_loan.business_id;
    insert into public.nyilora_domain_audit
      (business_id,branch_id,actor_staff_id,action,entity_type,entity_id,new_value)
    values(v_loan.business_id,v_loan.branch_id,v_actor.id,'one_time_rollover','loans',v_loan.id::text,
      jsonb_build_object('penalty',v_penalty,'date',v_today,'new_balance',v_new_balance));
    v_new:=v_new+1;
  end loop;
  return jsonb_build_object('ok',true,'new_rollovers',v_new,
    'existing_rollovers_moved_to_arrears',v_arrears);
end $$;
revoke all on function public.nyilora_apply_my_rollover_penalties() from public,anon;
grant execute on function public.nyilora_apply_my_rollover_penalties() to authenticated;
notify pgrst,'reload schema';
commit;

select pg_get_functiondef('public.nyilora_apply_my_rollover_penalties()'::regprocedure)
  ilike '%default_grace_period%' as configured_grace_ready;
