-- READ ONLY. Run in Nyilora Supabase after matching receipt ending C51A in the app.
with target as (
  select id,business_id from public.loan_clients
  where id='004343f5-44d3-4ee0-8fb6-e3265c8571ee'::uuid
    and business_id='BIZ-A1C8E7FBD382'
), payment as (
  select q.* from public.mpesa_callback_queue q
  where q.id='a3096fbf-9b34-433f-ab02-3d903c692947'::uuid
    and q.business_id='BIZ-A1C8E7FBD382'
    and q.trans_amount=700 and right(q.trans_id,4)='C51A'
), fee_match as (
  select m.* from public.nyilora_suspense_fee_matches m
  join payment p on p.id=m.source_id and p.business_id=m.business_id
  join target t on t.id=m.client_id and t.business_id=m.business_id
  where m.source_type='mpesa' and m.amount=700
), allocations as (
  select a.*,c.charge_type from public.nyilora_suspense_fee_allocations a
  join fee_match m on m.id=a.match_id and m.business_id=a.business_id
  join public.nyilora_charges c on c.id=a.charge_id and c.client_id=m.client_id
), journal as (
  select e.* from public.nyilora_accounting_entries e
  join allocations a on e.source_id=a.id::text and e.business_id=a.business_id
  where e.source_table='nyilora_suspense_fee_allocations'
)
select right(p.trans_id,4) receipt_last_four,p.confirmed,
  (select count(*) from fee_match) exact_client_matches,
  coalesce((select sum(amount) from allocations where charge_type='registration_fee'),0) registration_applied_kes,
  coalesce((select sum(amount) from allocations where charge_type='processing_fee'),0) processing_applied_kes,
  (select count(*) from public.nyilora_charges c join target t on t.id=c.client_id
    where c.charge_type='registration_fee' and c.source='system'
      and c.amount=200 and c.amount_paid=200 and c.status='paid') registration_paid_charges,
  (select count(*) from public.nyilora_charges c join target t on t.id=c.client_id
    where c.charge_type='processing_fee' and c.source='system'
      and c.application_id='ea313e17-9829-4c8c-8dd9-1f5a2f5e75a6'::uuid
      and c.amount=500 and c.amount_paid=500 and c.status='paid') processing_paid_charges,
  (select count(*) from journal) allocation_journal_rows,
  (select count(*) from public.loans l join target t on t.id=l.client_id
    where l.application_id='ea313e17-9829-4c8c-8dd9-1f5a2f5e75a6'::uuid) linked_loans
from payment p;
