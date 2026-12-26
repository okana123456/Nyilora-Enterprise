-- READ ONLY. Nyilora Enterprise: identify the KES 100 credited to the wrong Dorothy.
-- Run in Nyilora's Supabase SQL Editor. No ID numbers, phones, or full M-Pesa
-- references are returned. Do not correct a balance until the exact source is known.
with people as (
  select c.id,c.business_id,c.full_name
  from public.loan_clients c
  where c.business_id='BIZ-A1C8E7FBD382'
    and c.full_name ilike '%dorothy%'
), findings as (
  select 'CLIENT'::text as section,p.full_name as client,p.id::text as record_id,
    jsonb_build_object('client_id',p.id,
      'loans',(select count(*) from public.loans l where l.business_id=p.business_id and l.client_id=p.id)) as details
  from people p
  union all
  select 'FEE MATCH',p.full_name,m.id::text,
    jsonb_build_object('matched_at_kenya',to_char(m.matched_at at time zone 'Africa/Nairobi','YYYY-MM-DD HH24:MI'),
      'amount',m.amount,'receipt_last_four',right(m.payment_reference,4),
      'source_type',m.source_type,'source_id',m.source_id,
      'allocations',(select coalesce(jsonb_agg(jsonb_build_object(
        'allocation_id',a.id,'charge_id',a.charge_id,'charge_type',c.charge_type,
        'allocated',a.amount,'charge_paid_now',c.amount_paid,'charge_total',c.amount)),
        '[]'::jsonb)
        from public.nyilora_suspense_fee_allocations a
        join public.nyilora_charges c on c.id=a.charge_id and c.business_id=a.business_id
        where a.business_id=m.business_id and a.match_id=m.id))
  from public.nyilora_suspense_fee_matches m
  join people p on p.id=m.client_id and p.business_id=m.business_id
  where m.amount=100 and m.matched_at>=timestamptz '2026-12-10 00:00:00+03'
  union all
  select 'LOAN REPAYMENT',p.full_name,r.id::text,
    jsonb_build_object('recorded_at_kenya',to_char(r.created_at at time zone 'Africa/Nairobi','YYYY-MM-DD HH24:MI'),
      'amount',r.amount,'receipt_last_four',right(coalesce(r.payment_reference,r.receipt_no),4),
      'loan_no',l.loan_no,'loan_id',l.id,'loan_portion',r.loan_portion,
      'registration_portion',r.registration_fee_portion,'processing_portion',r.processing_fee_portion,
      'current_loan_balance',l.outstanding_balance,'notes',r.notes)
  from public.loan_repayments r
  join public.loans l on l.id=r.loan_id and l.business_id=r.business_id
  join people p on p.id=l.client_id and p.business_id=l.business_id
  where r.amount=100 and r.created_at>=timestamptz '2026-12-10 00:00:00+03'
  union all
  select 'CHARGE RECEIPT',p.full_name,r.id::text,
    jsonb_build_object('recorded_at_kenya',to_char(r.recorded_at at time zone 'Africa/Nairobi','YYYY-MM-DD HH24:MI'),
      'amount',r.amount,'receipt_last_four',right(r.payment_reference,4),
      'method',r.payment_method,'charge_id',c.id,'charge_type',c.charge_type,
      'charge_paid_now',c.amount_paid,'charge_total',c.amount)
  from public.nyilora_charge_receipts r
  join public.nyilora_charges c on c.id=r.charge_id and c.business_id=r.business_id
  join people p on p.id=c.client_id and p.business_id=c.business_id
  where r.amount=100 and r.recorded_at>=timestamptz '2026-12-10 00:00:00+03'
  union all
  select 'CURRENT CHARGE',p.full_name,c.id::text,
    jsonb_build_object('type',c.charge_type,'source',c.source,'status',c.status,
      'amount',c.amount,'paid',c.amount_paid,'loan_id',c.loan_id,
      'application_id',c.application_id)
  from public.nyilora_charges c
  join people p on p.id=c.client_id and p.business_id=c.business_id
  where c.charge_type in ('registration_fee','processing_fee')
  union all
  select 'CURRENT LOAN',p.full_name,l.id::text,
    jsonb_build_object('loan_no',l.loan_no,'status',l.status,'total_paid',l.total_paid,
      'outstanding',l.outstanding_balance,'total_payable',l.total_payable)
  from public.loans l
  join people p on p.id=l.client_id and p.business_id=l.business_id
)
select section,client,record_id,details from findings
order by client,section,record_id;
