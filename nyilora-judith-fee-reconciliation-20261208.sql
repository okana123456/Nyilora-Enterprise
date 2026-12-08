-- NYILORA ONLY: one-time correction for Judith's confirmed two fee payments.
-- Run the whole file once in Nyilora's Supabase SQL Editor. Any failed guard
-- rolls the whole transaction back. It does not send an SMS or touch Lilian.
begin;
do $$
declare
  v_business constant text := 'BIZ-A1C8E7FBD382';
  v_loan public.loans%rowtype;
  v_repayment public.loan_repayments%rowtype;
  v_schedule public.loan_schedules%rowtype;
  v_registration public.nyilora_charges%rowtype;
  v_processing public.nyilora_charges%rowtype;
  v_extra public.nyilora_charges%rowtype;
  v_duplicate public.nyilora_charge_receipts%rowtype;
  v_count integer;
  v_reg_from_300 numeric;
  v_proc_from_300 numeric;
begin
  select * into v_loan from public.loans
    where id='bb7bd2c1-652c-4d39-987f-f6f5dbd5d743' and business_id=v_business
    for update;
  if v_loan.id is null or v_loan.loan_no<>'421590' or v_loan.status<>'active'
    or v_loan.total_payable<>5000 or v_loan.total_paid<>360
    or v_loan.outstanding_balance<>4640
    or v_loan.registration_fee_due<>0 or v_loan.registration_fee_paid<>0
    or not exists(select 1 from public.loan_clients c where c.id=v_loan.client_id
      and c.business_id=v_business and lower(c.full_name) like '%judith%akinyi%ochieng%') then
    raise exception 'Judith loan state changed; stop and re-audit';
  end if;
  if exists(select 1 from public.nyilora_accounting_entries e
    where e.business_id=v_business and e.source_table='judith_fee_reconciliation_20261208') then
    raise exception 'This correction was already posted';
  end if;

  select * into v_repayment from public.loan_repayments
    where id='8df75ba5-021d-40e2-b6e4-2e49a8d50c3e'
      and business_id=v_business and loan_id=v_loan.id for update;
  if v_repayment.id is null or v_repayment.amount<>400
    or v_repayment.loan_portion<>400 or v_repayment.principal_portion<>320
    or v_repayment.interest_portion<>80 or v_repayment.registration_fee_portion<>0
    or v_repayment.processing_fee_portion<>0 or v_repayment.credit_portion<>0
    or not exists(select 1 from public.mpesa_callback_queue q
      where q.business_id=v_business and q.repayment_id=v_repayment.id
        and q.confirmed and q.trans_amount=400) then
    raise exception 'KES 400 repayment or its Paybill callback changed; stop and re-audit';
  end if;
  select count(*) into v_count from public.loan_repayments r
    where r.business_id=v_business and r.loan_id=v_loan.id;
  if v_count<>3 or (select sum(r.loan_portion) from public.loan_repayments r
      where r.business_id=v_business and r.loan_id=v_loan.id)<>760
    or (select count(*) from public.loan_repayments r
      where r.business_id=v_business and r.loan_id=v_loan.id
        and r.id<>v_repayment.id and r.amount=180 and r.loan_portion=180
        and r.payment_date>v_repayment.payment_date)<>2 then
    raise exception 'Judith repayment history changed; stop and re-audit';
  end if;
  select * into v_schedule from public.loan_schedules
    where business_id=v_business and loan_id=v_loan.id and installment_no=1 for update;
  if v_schedule.id is null or v_schedule.total_paid<>760
    or v_schedule.principal_paid<>0 or v_schedule.interest_paid<>0
    or (select sum(s.total_paid) from public.loan_schedules s
      where s.business_id=v_business and s.loan_id=v_loan.id)<>760 then
    raise exception 'Judith installment state changed; stop and re-audit';
  end if;

  select * into v_registration from public.nyilora_charges
    where id='1fb3429d-ea00-4057-94dd-d300329af223' and business_id=v_business for update;
  select * into v_processing from public.nyilora_charges
    where id='cd078cc6-d4aa-4db0-856d-2493aec8675a' and business_id=v_business for update;
  select * into v_extra from public.nyilora_charges
    where id='918784e0-d65a-48ca-8d86-10d4752d54e5' and business_id=v_business for update;
  select * into v_duplicate from public.nyilora_charge_receipts
    where id='ea68cc35-76d2-4113-980a-ad7dcc0bba4f' and business_id=v_business for update;
  if v_registration.id is null or v_registration.client_id<>v_loan.client_id
    or v_registration.loan_id is distinct from v_loan.id or v_registration.source<>'system'
    or v_registration.charge_type<>'registration_fee'
    or v_registration.amount<>200 or v_registration.amount_paid<>100
    or v_registration.status<>'partially_paid'
    or v_processing.id is null or v_processing.client_id<>v_loan.client_id
    or v_processing.loan_id is distinct from v_loan.id or v_processing.source<>'system'
    or v_processing.charge_type<>'processing_fee'
    or v_processing.amount<>500 or v_processing.amount_paid<>500
    or v_processing.status<>'paid'
    or v_extra.id is null or v_extra.client_id<>v_loan.client_id
    or v_extra.source<>'manual' or v_extra.charge_type<>'processing_fee'
    or v_extra.amount<>400 or v_extra.amount_paid<>0 or v_extra.status<>'pending'
    or v_extra.loan_id is not null
    or v_duplicate.id is null or v_duplicate.charge_id<>v_processing.id
    or v_duplicate.amount<>300 or v_duplicate.payment_method<>'mpesa'
    or upper(v_duplicate.payment_reference)<>'MPESA'
    or exists(select 1 from public.mpesa_callback_queue q
      where q.business_id=v_business and upper(q.trans_id)=upper(v_duplicate.payment_reference))
    or exists(select 1 from public.nyilora_suspense_fee_allocations a
      where a.business_id=v_business and a.charge_id=v_extra.id) then
    raise exception 'Judith fee charges or manual receipt changed; stop and re-audit';
  end if;
  select coalesce(sum(a.amount) filter(where a.charge_id=v_registration.id),0),
         coalesce(sum(a.amount) filter(where a.charge_id=v_processing.id),0)
    into v_reg_from_300,v_proc_from_300
    from public.nyilora_suspense_fee_allocations a
    join public.nyilora_suspense_fee_matches m
      on m.id=a.match_id and m.business_id=a.business_id
    where m.business_id=v_business and m.client_id=v_loan.client_id
      and m.amount=300 and m.id='7e4fc8b2-e6b1-4630-a154-10ad24bd34bc';
  if v_reg_from_300<>100 or v_proc_from_300<>200 then
    raise exception 'KES 300 Paybill fee allocation changed; stop and re-audit';
  end if;
  if (select count(*) from public.nyilora_accounting_entries e
      where e.business_id=v_business and e.source_table='nyilora_charges'
        and e.source_id=v_extra.id::text)<>2
    or (select count(*) from public.nyilora_accounting_entries e
      where e.business_id=v_business and e.source_table='nyilora_charge_receipts'
        and e.source_id=v_duplicate.id::text)<>2 then
    raise exception 'Judith original fee journal changed; stop and re-audit';
  end if;
  if not exists(select 1 from public.nyilora_accounting_entries e
      where e.business_id=v_business and e.source_table='nyilora_charges'
        and e.source_id=v_extra.id::text and e.entry_key='charge_income'
        and e.account_code='4020' and e.debit=0 and e.credit=400)
    or not exists(select 1 from public.nyilora_accounting_entries e
      where e.business_id=v_business and e.source_table='nyilora_charges'
        and e.source_id=v_extra.id::text and e.entry_key='charge_receivable'
        and e.account_code='1150' and e.debit=400 and e.credit=0)
    or not exists(select 1 from public.nyilora_accounting_entries e
      where e.business_id=v_business and e.source_table='nyilora_charge_receipts'
        and e.source_id=v_duplicate.id::text and e.entry_key='cash_received'
        and e.account_code='1010' and e.debit=300 and e.credit=0)
    or not exists(select 1 from public.nyilora_accounting_entries e
      where e.business_id=v_business and e.source_table='nyilora_charge_receipts'
        and e.source_id=v_duplicate.id::text and e.entry_key='charge_receivable'
        and e.account_code='1150' and e.debit=0 and e.credit=300) then
    raise exception 'Judith original fee journal amounts changed; stop and re-audit';
  end if;

  -- Retain the exact old rows in the tenant audit before removing duplicate
  -- records. The real Paybill receipts and callback records stay intact.
  insert into public.nyilora_domain_audit
    (business_id,branch_id,action,entity_type,entity_id,old_value,new_value)
  values
    (v_business,v_loan.branch_id,'duplicate_fee_receipt_removed',
      'nyilora_charge_receipts',v_duplicate.id::text,to_jsonb(v_duplicate),
      jsonb_build_object('reason','same KES 300 recorded in Paybill fee match')),
    (v_business,v_loan.branch_id,'duplicate_manual_charge_removed',
      'nyilora_charges',v_extra.id::text,to_jsonb(v_extra),
      jsonb_build_object('reason','standard KES 500 processing charge already exists')),
    (v_business,v_loan.branch_id,'fee_payment_reclassified',
      'loan_repayments',v_repayment.id::text,to_jsonb(v_repayment),
      jsonb_build_object('loan_portion',0,'registration',100,'processing',300));

  delete from public.nyilora_charge_receipts where id=v_duplicate.id and business_id=v_business;
  delete from public.nyilora_charges where id=v_extra.id and business_id=v_business;

  update public.loan_repayments set loan_portion=0,principal_portion=0,
    interest_portion=0,registration_fee_portion=100,processing_fee_portion=300,
    sms_balance_after=5000,
    notes=concat_ws(' | ',notes,'Corrected 2026-12-08: Paybill KES 400 pays fees, not loan'),
    updated_at=now()
  where id=v_repayment.id and business_id=v_business;
  with later as (
    select r.id,5000-sum(r.loan_portion) over
      (order by r.payment_date,r.id) as corrected_balance
    from public.loan_repayments r
    where r.business_id=v_business and r.loan_id=v_loan.id and r.id<>v_repayment.id
  )
  update public.loan_repayments r set sms_balance_after=later.corrected_balance,
    updated_at=now() from later where r.id=later.id;
  update public.loan_schedules set total_paid=360,status='partial',updated_at=now()
    where id=v_schedule.id and business_id=v_business;
  update public.nyilora_charges set amount_paid=200,status='paid',
    settled_at=v_repayment.payment_date,settled_by=v_repayment.collected_by,
    settlement_note='Paybill fee payments reconciled 2026-12-08',updated_at=now()
    where id=v_registration.id and business_id=v_business;
  update public.nyilora_charges set settlement_note='Paybill fee payments reconciled 2026-12-08',
    updated_at=now() where id=v_processing.id and business_id=v_business;
  update public.loans set registration_fee_due=200,registration_fee_paid=200,
    processing_fee_paid=500,updated_at=now()
    where id=v_loan.id and business_id=v_business;

  -- Reverse false cash and extra fee income, then move the KES 400 from
  -- principal/interest to the already accrued fee receivable. Original
  -- journal entries remain visible for audit; no new money is recorded.
  insert into public.nyilora_accounting_entries
    (business_id,branch_id,entry_date,account_code,account_name,account_type,
     debit,credit,description,source_table,source_id,entry_key,loan_id)
  values
    (v_business,v_loan.branch_id,(now() at time zone 'Africa/Nairobi')::date,'1150','Client Charges Receivable','asset',300,0,
      'Reverse duplicate manual KES 300 receipt','judith_fee_reconciliation_20261208',v_loan.id::text,'duplicate_receipt_ar',v_loan.id),
    (v_business,v_loan.branch_id,(now() at time zone 'Africa/Nairobi')::date,'1010','M-Pesa','asset',0,300,
      'Reverse duplicate manual KES 300 receipt','judith_fee_reconciliation_20261208',v_loan.id::text,'duplicate_receipt_cash',v_loan.id),
    (v_business,v_loan.branch_id,(now() at time zone 'Africa/Nairobi')::date,'4020','Processing Fee Income','income',400,0,
      'Reverse duplicate KES 400 processing charge','judith_fee_reconciliation_20261208',v_loan.id::text,'extra_charge_income',v_loan.id),
    (v_business,v_loan.branch_id,(now() at time zone 'Africa/Nairobi')::date,'1150','Client Charges Receivable','asset',0,400,
      'Reverse duplicate KES 400 processing charge','judith_fee_reconciliation_20261208',v_loan.id::text,'extra_charge_ar',v_loan.id),
    (v_business,v_loan.branch_id,(now() at time zone 'Africa/Nairobi')::date,'1100','Loans Receivable','asset',320,0,
      'Move KES 400 fee payment off loan','judith_fee_reconciliation_20261208',v_loan.id::text,'restore_principal',v_loan.id),
    (v_business,v_loan.branch_id,(now() at time zone 'Africa/Nairobi')::date,'4000','Interest Income','income',80,0,
      'Move KES 400 fee payment off loan','judith_fee_reconciliation_20261208',v_loan.id::text,'reverse_interest',v_loan.id),
    (v_business,v_loan.branch_id,(now() at time zone 'Africa/Nairobi')::date,'1150','Client Charges Receivable','asset',0,400,
      'Apply KES 400 Paybill to registration and processing','judith_fee_reconciliation_20261208',v_loan.id::text,'clear_fee_receivable',v_loan.id);

  if (select sum(r.loan_portion) from public.loan_repayments r
      where r.business_id=v_business and r.loan_id=v_loan.id)<>360
    or (select sum(s.total_paid) from public.loan_schedules s
      where s.business_id=v_business and s.loan_id=v_loan.id)<>360
    or (select amount_paid from public.nyilora_charges where id=v_registration.id)<>200
    or (select amount_paid from public.nyilora_charges where id=v_processing.id)<>500
    or exists(select 1 from public.nyilora_charges c where c.id=v_extra.id)
    or exists(select 1 from public.nyilora_charge_receipts cr where cr.id=v_duplicate.id)
    or (select count(*) from public.nyilora_accounting_entries e
      where e.business_id=v_business and e.source_table='judith_fee_reconciliation_20261208')<>7 then
    raise exception 'Post-correction reconciliation failed; transaction rolled back';
  end if;
end $$;
commit;

select l.loan_no,l.total_payable,l.total_paid,l.outstanding_balance,
  (select sum(r.loan_portion) from public.loan_repayments r
    where r.loan_id=l.id and r.business_id=l.business_id) as repayment_loan_total,
  (select sum(s.total_paid) from public.loan_schedules s
    where s.loan_id=l.id and s.business_id=l.business_id) as installment_paid_total,
  (select jsonb_object_agg(c.charge_type,c.amount_paid) from public.nyilora_charges c
    where c.loan_id=l.id and c.business_id=l.business_id
      and c.charge_type in ('registration_fee','processing_fee')) as fees_paid,
  (select count(*) from public.nyilora_accounting_entries e
    where e.business_id=l.business_id and e.source_table='judith_fee_reconciliation_20261208') as correction_journal_rows
from public.loans l where l.id='bb7bd2c1-652c-4d39-987f-f6f5dbd5d743'
  and l.business_id='BIZ-A1C8E7FBD382';
