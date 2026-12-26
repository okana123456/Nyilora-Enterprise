-- NYILORA ENTERPRISE ONLY. Run AFTER migration 0049 in Nyilora's SQL Editor.
-- Reverses Jacinter loan 630605's premature 24 Dec rollover. Preserves every repayment.
-- The sent 24 Dec SMS remains as history; staff should explain its superseded balance.
-- Any failed check aborts and rolls back the entire transaction.
begin;
do $$
declare
  v_business constant text := 'BIZ-A1C8E7FBD382';
  v_loan public.loans%rowtype;
  v_penalty public.loan_penalties%rowtype;
  v_charge public.nyilora_charges%rowtype;
  v_today date := (now() at time zone 'Africa/Nairobi')::date;
  v_rows integer;
begin
  perform pg_advisory_xact_lock(hashtext('nyilora-jacinter-630605-premature-rollover-20261226'));
  if pg_get_functiondef('public.nyilora_apply_my_rollover_penalties()'::regprocedure)
    not ilike '%default_grace_period%' then
    raise exception 'Deploy the configured-grace migration first';
  end if;
  if (select default_grace_period from public.loan_settings where business_id=v_business)<>7
    or (select grace_period_days from public.loan_products where id=
      (select product_id from public.loans where business_id=v_business and loan_no='630605'))<>0 then
    raise exception 'Grace settings changed; review before correction';
  end if;
  select * into v_loan from public.loans
    where business_id=v_business and id='1731ec14-1f60-4563-be46-e0586e358e26'::uuid for update;
  select * into v_penalty from public.loan_penalties
    where business_id=v_business and id='da05d0b4-f6c4-402f-a502-3aac62731011'::uuid for update;
  select * into v_charge from public.nyilora_charges
    where business_id=v_business and id='949f4a69-000c-49cd-bd1a-e5208bf48e69'::uuid for update;
  if v_loan.id is null or v_penalty.id is null or v_charge.id is null
    or v_loan.loan_no<>'630605' or v_loan.status<>'active'
    or v_loan.disbursement_date<>'2026-11-23' or v_loan.first_repayment_date<>'2026-11-30'
    or v_loan.term_weeks<>4 or v_loan.principal_amount<>5000 or v_loan.total_interest<>1000
    or v_loan.maturity_date<>'2027-01-14' or v_loan.total_payable<>6135.95
    or v_loan.total_paid<>3781 or v_loan.outstanding_balance<>2354.95
    or not v_loan.rollover_applied or not v_loan.penalty_applied
    or v_penalty.loan_id<>v_loan.id or v_penalty.penalty_amount<>135.95
    or v_penalty.date_charged<>'2026-12-24' or v_penalty.is_waived
    or v_charge.loan_id<>v_loan.id or v_charge.charge_type<>'penalty'
    or v_charge.amount<>135.95 or v_charge.amount_paid<>0
    or v_charge.status<>'pending' or v_charge.source<>'system' then
    raise exception 'Jacinter loan or penalty changed; no correction made';
  end if;
  if (select count(*) from public.loan_schedules s
      where s.business_id=v_business and s.loan_id=v_loan.id)<>7
    or (select count(*) from public.loan_repayments r
      where r.business_id=v_business and r.loan_id=v_loan.id)<>9
    or (select coalesce(sum(r.loan_portion),0) from public.loan_repayments r
      where r.business_id=v_business and r.loan_id=v_loan.id)<>3781
    or exists(select 1 from public.loan_repayments r
      where r.business_id=v_business and r.loan_id=v_loan.id and r.penalty_portion<>0)
    or (select coalesce(sum(s.total_paid),0) from public.loan_schedules s
      where s.business_id=v_business and s.loan_id=v_loan.id)<>3781
    or (select count(*) from public.loan_schedules s
      where s.business_id=v_business and s.loan_id=v_loan.id
        and ((s.id='56aad3d1-8090-49a4-90d4-5afad5f2189a' and s.installment_no=3
              and s.due_date='2026-12-14' and s.total_due=1500 and s.total_paid=281 and s.status='superseded')
          or (s.id='1f459d57-62e5-4800-aa24-3bd7b2dba551' and s.installment_no=4
              and s.due_date='2026-12-21' and s.total_due=1500 and s.total_paid=0 and s.status='superseded')
          or (s.id='2406a712-af99-42c9-aa87-75de441ccf17' and s.installment_no=5
              and s.total_due=951.65 and s.total_paid=500 and s.status='partial')
          or (s.id='1e898212-8ba8-4a71-b2a3-9134b550515f' and s.installment_no=6
              and s.total_due=951.65 and s.total_paid=0 and s.status='pending')
          or (s.id='8528b835-3522-48c2-9de1-b1e3aaebdfa4' and s.installment_no=7
              and s.total_due=951.65 and s.total_paid=0 and s.status='pending')))<>5 then
    raise exception 'Jacinter payments or schedules changed; no correction made';
  end if;
  if (select count(*) from public.nyilora_accounting_entries e
      where e.business_id=v_business and e.source_table='nyilora_charges'
        and e.source_id=v_charge.id::text)<>2
    or (select count(*) from public.nyilora_accounting_entries e
      where e.business_id=v_business and e.source_table='nyilora_charges'
        and e.source_id=v_charge.id::text
        and ((e.entry_key='charge_receivable' and e.account_code='1150' and e.debit=135.95 and e.credit=0)
          or (e.entry_key='charge_income' and e.account_code='4010' and e.debit=0 and e.credit=135.95)))<>2 then
    raise exception 'Penalty journal differs from audit; no correction made';
  end if;
  insert into public.nyilora_domain_audit
    (business_id,branch_id,action,entity_type,entity_id,old_value,new_value)
  values(v_business,v_loan.branch_id,'reverse_premature_rollover','loans',v_loan.id::text,
    jsonb_build_object('maturity',v_loan.maturity_date,'total_payable',v_loan.total_payable,
      'outstanding',v_loan.outstanding_balance,'paid',v_loan.total_paid,
      'penalty_id',v_penalty.id,'charge_id',v_charge.id,
      'rolled_schedule_ids',jsonb_build_array('2406a712-af99-42c9-aa87-75de441ccf17',
        '1e898212-8ba8-4a71-b2a3-9134b550515f','8528b835-3522-48c2-9de1-b1e3aaebdfa4')),
    jsonb_build_object('reason','24 Dec rollover occurred within seven-day grace',
      'maturity','2026-12-21','total_payable',6000,'outstanding',2219,
      'rolled_payment_returned_to_installment_3',500));

  delete from public.loan_schedules where business_id=v_business and loan_id=v_loan.id
    and id in ('2406a712-af99-42c9-aa87-75de441ccf17',
      '1e898212-8ba8-4a71-b2a3-9134b550515f','8528b835-3522-48c2-9de1-b1e3aaebdfa4');
  get diagnostics v_rows=row_count;
  if v_rows<>3 then raise exception 'Rolled schedule deletion incomplete'; end if;
  update public.loan_schedules set total_paid=781,
    status=case when due_date<v_today then 'overdue' else 'partial' end,updated_at=now()
  where business_id=v_business and loan_id=v_loan.id
    and id='56aad3d1-8090-49a4-90d4-5afad5f2189a';
  get diagnostics v_rows=row_count;
  if v_rows<>1 then raise exception 'Original third installment missing'; end if;
  update public.loan_schedules set status=case when due_date<v_today then 'overdue' else 'pending' end,
    updated_at=now()
  where business_id=v_business and loan_id=v_loan.id
    and id='1f459d57-62e5-4800-aa24-3bd7b2dba551';
  get diagnostics v_rows=row_count;
  if v_rows<>1 then raise exception 'Original fourth installment missing'; end if;

  update public.loan_penalties set is_waived=true,waived_at=now()
  where business_id=v_business and id=v_penalty.id;
  update public.nyilora_charges set status='waived',settled_at=now(),
    settlement_note='Premature rollover within seven-day grace; no penalty due',updated_at=now()
  where business_id=v_business and id=v_charge.id;
  insert into public.nyilora_accounting_entries
    (business_id,branch_id,entry_date,account_code,account_name,account_type,debit,credit,
      description,source_table,source_id,entry_key,loan_id)
  values
    (v_business,v_loan.branch_id,v_today,'4010','Penalty Income','income',135.95,0,
      'Premature rollover penalty reversed','nyilora_charges',v_charge.id::text,
      'waiver_income_reversal',v_loan.id),
    (v_business,v_loan.branch_id,v_today,'1150','Client Charges Receivable','asset',0,135.95,
      'Premature rollover penalty reversed','nyilora_charges',v_charge.id::text,
      'waiver_receivable_reversal',v_loan.id);
  update public.loans set total_payable=6000,outstanding_balance=2219,
    weekly_installment=1500,maturity_date='2026-12-21',
    arrears_amount=2219,overdue_days=greatest(0,v_today-'2026-12-14'::date),
    rollover_applied=false,penalty_applied=false,updated_at=now()
  where business_id=v_business and id=v_loan.id;
  if (select count(*) from public.loan_schedules s
      where s.business_id=v_business and s.loan_id=v_loan.id)<>4
    or (select sum(s.total_paid) from public.loan_schedules s
      where s.business_id=v_business and s.loan_id=v_loan.id)<>3781
    or (select sum(s.total_due) from public.loan_schedules s
      where s.business_id=v_business and s.loan_id=v_loan.id)<>6000 then
    raise exception 'Post-correction schedule does not reconcile';
  end if;
end $$;
commit;

select l.loan_no,l.status,l.term_weeks,l.maturity_date,l.total_payable,l.total_paid,
  l.outstanding_balance,l.arrears_amount,
  (select count(*) from public.loan_schedules s where s.loan_id=l.id) as installments,
  (select sum(s.total_paid) from public.loan_schedules s where s.loan_id=l.id) as schedule_paid,
  (select bool_and(p.is_waived) from public.loan_penalties p where p.loan_id=l.id
    and p.reason ilike '%rollover%') as premature_penalty_waived
from public.loans l
where l.business_id='BIZ-A1C8E7FBD382' and l.loan_no='630605';
