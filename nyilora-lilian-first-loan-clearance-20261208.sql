-- NYILORA ONLY. One-time, guarded correction of Lilian's FIRST loan.
-- The KES 500 and KES 200 November receipts become loan repayments again.
-- The corresponding first-loan fees are waived under the owner's instruction.
-- No new cash or M-Pesa receipt is created. The second loan is untouched.
-- Run the WHOLE file once in Nyilora's Supabase SQL Editor. Any failed guard
-- rolls back the entire correction.
begin;
do $$
declare
  v_business constant text := 'BIZ-A1C8E7FBD382';
  v_loan public.loans%rowtype;
  v_schedule public.loan_schedules%rowtype;
  v_500 public.loan_repayments%rowtype;
  v_200 public.loan_repayments%rowtype;
  v_processing public.nyilora_charges%rowtype;
  v_registration public.nyilora_charges%rowtype;
  v_match_500 public.nyilora_suspense_fee_matches%rowtype;
  v_match_200 public.nyilora_suspense_fee_matches%rowtype;
  v_alloc_500 public.nyilora_suspense_fee_allocations%rowtype;
  v_alloc_200 public.nyilora_suspense_fee_allocations%rowtype;
begin
  select * into v_loan from public.loans
    where id='dbc4abfb-a127-4450-bb33-533573345cc2'
      and business_id=v_business for update;
  if v_loan.id is null or v_loan.loan_no<>'918634'
    or v_loan.principal_amount<>4000 or v_loan.total_payable<>5250
    or v_loan.total_paid<>4550 or v_loan.outstanding_balance<>700
    or v_loan.status<>'active' or v_loan.processing_fee<>500
    or v_loan.processing_fee_paid<>500
    or not exists(select 1 from public.loan_clients c
      where c.id=v_loan.client_id and c.business_id=v_business
        and lower(c.full_name) like '%lilian%atieno%onyango%') then
    raise exception 'First loan changed; no correction was made';
  end if;
  if exists(select 1 from public.nyilora_accounting_entries e
    where e.business_id=v_business
      and e.source_table='lilian_first_loan_clearance_20261208') then
    raise exception 'First-loan correction was already posted';
  end if;
  if (select coalesce(sum(r.loan_portion),0) from public.loan_repayments r
      where r.business_id=v_business and r.loan_id=v_loan.id)<>4550
    or (select coalesce(sum(s.total_paid),0) from public.loan_schedules s
      where s.business_id=v_business and s.loan_id=v_loan.id)<>4550 then
    raise exception 'Repayment or installment totals changed';
  end if;

  select * into v_500 from public.loan_repayments
    where id='2e8c2822-3fb2-4fbd-acfa-8cadff8071d5'
      and business_id=v_business and loan_id=v_loan.id for update;
  select * into v_200 from public.loan_repayments
    where id='24107ae8-d734-4a1e-9308-734a6e0c1f19'
      and business_id=v_business and loan_id=v_loan.id for update;
  if v_500.id is null or v_500.amount<>500 or v_500.loan_portion<>0
    or v_500.processing_fee_portion<>500 or v_500.registration_fee_portion<>0
    or v_500.principal_portion<>0 or v_500.interest_portion<>0
    or v_200.id is null or v_200.amount<>200 or v_200.loan_portion<>0
    or v_200.registration_fee_portion<>200 or v_200.processing_fee_portion<>0
    or v_200.principal_portion<>0 or v_200.interest_portion<>0
    or not exists(select 1 from public.mpesa_callback_queue q
      where q.business_id=v_business and q.repayment_id=v_500.id
        and q.confirmed and q.trans_amount=500)
    or not exists(select 1 from public.mpesa_callback_queue q
      where q.business_id=v_business and q.repayment_id=v_200.id
        and q.confirmed and q.trans_amount=200) then
    raise exception 'November receipts changed; no correction was made';
  end if;

  select * into v_schedule from public.loan_schedules
    where business_id=v_business and loan_id=v_loan.id and installment_no=5
    for update;
  if v_schedule.id is null or v_schedule.total_due<>1050
    or v_schedule.total_paid<>350 or v_schedule.status<>'partial'
    or (select count(*) from public.loan_schedules s
      where s.business_id=v_business and s.loan_id=v_loan.id)<>5 then
    raise exception 'First-loan schedule changed; no correction was made';
  end if;

  select * into v_processing from public.nyilora_charges
    where id='239994d4-2050-4a6a-a7ec-5bc4c8158f2d'
      and business_id=v_business for update;
  select * into v_registration from public.nyilora_charges
    where id='1b424ee8-9fd6-487d-833d-08254e279922'
      and business_id=v_business for update;
  if v_processing.id is null or v_processing.client_id<>v_loan.client_id
    or v_processing.loan_id is distinct from v_loan.id
    or v_processing.charge_type<>'processing_fee' or v_processing.source<>'system'
    or v_processing.amount<>500 or v_processing.amount_paid<>500
    or v_processing.status<>'paid'
    or v_registration.id is null or v_registration.client_id<>v_loan.client_id
    or v_registration.loan_id is distinct from v_loan.id
    or v_registration.charge_type<>'registration_fee' or v_registration.source<>'system'
    or v_registration.amount<>200 or v_registration.amount_paid<>200
    or v_registration.status<>'paid'
    or exists(select 1 from public.nyilora_charge_receipts cr
      where cr.business_id=v_business
        and cr.charge_id in (v_processing.id,v_registration.id))
    or exists(select 1 from public.nyilora_excess_allocations ea
      where ea.business_id=v_business and ea.action='charge_payment'
        and ea.charge_id in (v_processing.id,v_registration.id)) then
    raise exception 'First-loan fee records changed; no correction was made';
  end if;

  select * into v_match_500 from public.nyilora_suspense_fee_matches
    where id='e93cdb36-6338-4517-9dcb-195acdf17d15'
      and business_id=v_business and client_id=v_loan.client_id for update;
  select * into v_match_200 from public.nyilora_suspense_fee_matches
    where id='3f4009eb-d263-48b1-a1e6-883fd6dd22c6'
      and business_id=v_business and client_id=v_loan.client_id for update;
  select * into v_alloc_500 from public.nyilora_suspense_fee_allocations
    where business_id=v_business and match_id=v_match_500.id for update;
  select * into v_alloc_200 from public.nyilora_suspense_fee_allocations
    where business_id=v_business and match_id=v_match_200.id for update;
  if v_match_500.id is null or v_match_500.amount<>500
    or upper(v_match_500.payment_reference)<>upper(v_500.payment_reference)
    or v_match_200.id is null or v_match_200.amount<>200
    or upper(v_match_200.payment_reference)<>upper(v_200.payment_reference)
    or v_alloc_500.id is null or v_alloc_500.charge_id<>v_processing.id
    or v_alloc_500.amount<>500 or v_alloc_200.id is null
    or v_alloc_200.charge_id<>v_registration.id or v_alloc_200.amount<>200
    or (select count(*) from public.nyilora_suspense_fee_allocations a
      where a.business_id=v_business and a.match_id=v_match_500.id)<>1
    or (select count(*) from public.nyilora_suspense_fee_allocations a
      where a.business_id=v_business and a.match_id=v_match_200.id)<>1 then
    raise exception 'Fee matches changed; no correction was made';
  end if;
  if (select count(*) from public.nyilora_accounting_entries e
      where e.business_id=v_business and e.source_table='nyilora_suspense_fee_allocations'
        and e.source_id in (v_alloc_500.id::text,v_alloc_200.id::text))<>4
    or not exists(select 1 from public.nyilora_accounting_entries e
      where e.business_id=v_business and e.source_table='nyilora_suspense_fee_allocations'
        and e.source_id=v_alloc_500.id::text and e.account_code='1150'
        and e.entry_key='fee_receivable_cleared' and e.credit=500)
    or not exists(select 1 from public.nyilora_accounting_entries e
      where e.business_id=v_business and e.source_table='nyilora_suspense_fee_allocations'
        and e.source_id=v_alloc_200.id::text and e.account_code='1150'
        and e.entry_key='fee_receivable_cleared' and e.credit=200)
    or not exists(select 1 from public.nyilora_accounting_entries e
      where e.business_id=v_business and e.source_table='nyilora_charges'
        and e.source_id=v_processing.id::text and e.entry_key='charge_income'
        and e.account_code='4020' and e.credit=500)
    or not exists(select 1 from public.nyilora_accounting_entries e
      where e.business_id=v_business and e.source_table='nyilora_charges'
        and e.source_id=v_registration.id::text and e.entry_key='charge_income'
        and e.account_code='4030' and e.credit=200) then
    raise exception 'Fee journal changed; no correction was made';
  end if;

  insert into public.nyilora_domain_audit
    (business_id,branch_id,action,entity_type,entity_id,old_value,new_value)
  values(v_business,v_loan.branch_id,'first_loan_cleared_by_owner_instruction',
    'loans',v_loan.id::text,
    jsonb_build_object('loan',to_jsonb(v_loan),'repayment_500',to_jsonb(v_500),
      'repayment_200',to_jsonb(v_200),'week_5',to_jsonb(v_schedule),
      'processing_charge',to_jsonb(v_processing),
      'registration_charge',to_jsonb(v_registration),
      'fee_match_500',to_jsonb(v_match_500),'fee_match_200',to_jsonb(v_match_200),
      'allocation_500',to_jsonb(v_alloc_500),'allocation_200',to_jsonb(v_alloc_200)),
    jsonb_build_object('loan_paid',5250,'loan_balance',0,'loan_status','completed',
      'first_loan_fee_status','waived','no_new_cash_recorded',true));

  -- Remove the mistaken fee allocations, retaining their original journal
  -- entries and the full old rows in the audit above.
  delete from public.nyilora_suspense_fee_allocations
    where id in (v_alloc_500.id,v_alloc_200.id) and business_id=v_business;
  delete from public.nyilora_suspense_fee_matches
    where id in (v_match_500.id,v_match_200.id) and business_id=v_business;

  update public.loan_repayments set loan_portion=500,
    principal_portion=380.95,interest_portion=119.05,
    processing_fee_portion=0,registration_fee_portion=0,
    sms_balance_after=2600,
    notes=concat_ws(' | ',notes,'2026-12-08 first-loan clearance: returned from fee allocation'),
    updated_at=now()
    where id=v_500.id and business_id=v_business;
  update public.loan_repayments set loan_portion=200,
    principal_portion=152.38,interest_portion=47.62,
    processing_fee_portion=0,registration_fee_portion=0,
    sms_balance_after=2400,
    notes=concat_ws(' | ',notes,'2026-12-08 first-loan clearance: returned from fee allocation'),
    updated_at=now()
    where id=v_200.id and business_id=v_business;
  update public.loan_schedules set total_paid=1050,status='paid',updated_at=now()
    where id=v_schedule.id and business_id=v_business;
  update public.loans set total_paid=5250,outstanding_balance=0,status='completed',
    arrears_amount=0,overdue_days=0,
    processing_fee=0,processing_fee_paid=0,
    registration_fee_due=0,registration_fee_paid=0,updated_at=now()
    where id=v_loan.id and business_id=v_business;
  update public.nyilora_charges set amount_paid=0,status='waived',
    settled_at=now(),settled_by=null,
    settlement_note='Waived on 2026-12-08 under owner instruction when first loan cleared',
    updated_at=now()
    where id in (v_processing.id,v_registration.id) and business_id=v_business;

  -- Move KES 700 of already-received cash from fee settlement to the loan,
  -- and reverse both waived fees. No cash account is touched.
  insert into public.nyilora_accounting_entries
    (business_id,branch_id,entry_date,account_code,account_name,account_type,
     debit,credit,description,source_table,source_id,entry_key,loan_id)
  values
    (v_business,v_loan.branch_id,(now() at time zone 'Africa/Nairobi')::date,
      '1150','Client Charges Receivable','asset',700,0,
      'Return November KES 700 fee allocation to first loan',
      'lilian_first_loan_clearance_20261208',v_loan.id::text,'reverse_fee_settlement',v_loan.id),
    (v_business,v_loan.branch_id,(now() at time zone 'Africa/Nairobi')::date,
      '1100','Principal Receivable','asset',0,533.33,
      'Clear remaining first-loan principal',
      'lilian_first_loan_clearance_20261208',v_loan.id::text,'principal_recovered',v_loan.id),
    (v_business,v_loan.branch_id,(now() at time zone 'Africa/Nairobi')::date,
      '4000','Interest Income','income',0,166.67,
      'Clear remaining first-loan interest',
      'lilian_first_loan_clearance_20261208',v_loan.id::text,'interest_recovered',v_loan.id),
    (v_business,v_loan.branch_id,(now() at time zone 'Africa/Nairobi')::date,
      '4020','Processing Fee Income','income',500,0,
      'Waive first-loan processing fee',
      'lilian_first_loan_clearance_20261208',v_loan.id::text,'processing_fee_waived',v_loan.id),
    (v_business,v_loan.branch_id,(now() at time zone 'Africa/Nairobi')::date,
      '4030','Registration Fee Income','income',200,0,
      'Waive first-loan registration fee',
      'lilian_first_loan_clearance_20261208',v_loan.id::text,'registration_fee_waived',v_loan.id),
    (v_business,v_loan.branch_id,(now() at time zone 'Africa/Nairobi')::date,
      '1150','Client Charges Receivable','asset',0,700,
      'Clear waived first-loan fee receivable',
      'lilian_first_loan_clearance_20261208',v_loan.id::text,'waived_fees_receivable',v_loan.id);

  if (select sum(r.loan_portion) from public.loan_repayments r
      where r.business_id=v_business and r.loan_id=v_loan.id)<>5250
    or (select sum(s.total_paid) from public.loan_schedules s
      where s.business_id=v_business and s.loan_id=v_loan.id)<>5250
    or (select count(*) from public.nyilora_accounting_entries e
      where e.business_id=v_business
        and e.source_table='lilian_first_loan_clearance_20261208')<>6
    or (select sum(e.debit) from public.nyilora_accounting_entries e
      where e.business_id=v_business
        and e.source_table='lilian_first_loan_clearance_20261208')<>1400
    or (select sum(e.credit) from public.nyilora_accounting_entries e
      where e.business_id=v_business
        and e.source_table='lilian_first_loan_clearance_20261208')<>1400
    or exists(select 1 from public.nyilora_suspense_fee_matches m
      where m.id in (v_match_500.id,v_match_200.id))
    or exists(select 1 from public.nyilora_charges c
      where c.id in (v_processing.id,v_registration.id) and c.status<>'waived') then
    raise exception 'Final first-loan reconciliation failed; all changes rolled back';
  end if;
end $$;
commit;

select l.loan_no,l.status,l.total_payable,l.total_paid,l.outstanding_balance,
  (select sum(r.loan_portion) from public.loan_repayments r
    where r.business_id=l.business_id and r.loan_id=l.id) as repayment_loan_total,
  (select sum(s.total_paid) from public.loan_schedules s
    where s.business_id=l.business_id and s.loan_id=l.id) as installment_paid_total,
  (select jsonb_object_agg(c.charge_type,c.status) from public.nyilora_charges c
    where c.business_id=l.business_id and c.loan_id=l.id
      and c.charge_type in ('registration_fee','processing_fee')) as first_loan_fees
from public.loans l where l.business_id='BIZ-A1C8E7FBD382'
  and l.id='dbc4abfb-a127-4450-bb33-533573345cc2';
