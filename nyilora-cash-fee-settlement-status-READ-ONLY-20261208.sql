-- NYILORA ENTERPRISE ONLY (BIZ-A1C8E7FBD382). READ-ONLY. Changes nothing.
-- Purpose: show whether nyilora-settle-attested-cash-fees-20261208.sql has
-- already been applied, and what remains open. Safe to run any number of times.
-- Run the whole file in Nyilora's Supabase SQL Editor and copy the result rows back.
with
  b as (select 'BIZ-A1C8E7FBD382'::text as biz),
  audit as (
    select count(*) as n from public.nyilora_domain_audit a, b
    where a.business_id=b.biz and a.action='owner_attested_bulk_cash_fees_20261208'),
  receipts as (
    select c.charge_type, count(*) as n, coalesce(sum(r.amount),0) as kes,
      count(*) filter (where c.status<>'paid' or c.amount_paid<>c.amount) as not_settled
    from public.nyilora_charge_receipts r
    join public.nyilora_charges c on c.id=r.charge_id and c.business_id=r.business_id, b
    where r.business_id=b.biz and r.payment_reference like 'HIST-CASH-20261208-%'
    group by c.charge_type),
  open_fees as (
    select c.charge_type, c.status, c.source, count(*) as n,
      coalesce(sum(c.amount-c.amount_paid),0) as kes_open
    from public.nyilora_charges c, b
    where c.business_id=b.biz
      and c.charge_type in ('registration_fee','processing_fee')
      and c.status in ('pending','partially_paid') and c.amount>c.amount_paid
    group by c.charge_type, c.status, c.source),
  journal as (
    select e.entry_key, coalesce(sum(e.debit),0) as dr, coalesce(sum(e.credit),0) as cr
    from public.nyilora_accounting_entries e, b
    where e.business_id=b.biz and e.source_table='nyilora_charge_receipts'
      and e.description like 'Owner-confirmed historical cash fee HIST-CASH-20261208-%'
    group by e.entry_key),
  trig as (
    select string_agg(event_object_table||'.'||trigger_name||' ('||action_timing||' '||event_manipulation||')',
      '; ' order by event_object_table, trigger_name) as list
    from information_schema.triggers
    where trigger_schema='public'
      and event_object_table in ('nyilora_charge_receipts','nyilora_charges','loans'))
select 1 as ord, 'A. Settlement audit rows (49 = already applied, 0 = not applied)' as check_item,
  (select n::text from audit) as result
union all
select 2, 'B. HIST-CASH receipts: '||charge_type,
  n||' receipts, KES '||kes||', not settled: '||not_settled from receipts
union all
select 3, 'C. Open standard fees now: '||charge_type||' / '||status||' / '||coalesce(source,'?'),
  n||' charges, KES '||kes_open||' open' from open_fees
union all
select 4, 'D. HIST-CASH journal: '||entry_key, 'debit '||dr||', credit '||cr from journal
union all
select 5, 'E. Live triggers on charges / receipts / loans', coalesce((select list from trig),'none')
order by 1, 2;
