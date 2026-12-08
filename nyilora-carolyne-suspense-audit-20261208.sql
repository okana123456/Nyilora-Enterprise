-- READ ONLY. Nyilora Enterprise only. No national ID, phone or full receipt is returned.
with target as (
  select c.id,c.business_id,c.full_name,c.id_number from public.loan_clients c
  where c.business_id='BIZ-A1C8E7FBD382' and c.full_name ilike '%ngeso%'
), payments as (
  select q.id,q.business_id,q.trans_id,q.trans_amount,q.created_at,
    q.confirmed,q.dismissed,q.loan_id,q.repayment_id,q.bill_ref_number,
    coalesce(q.review_reason,case when q.recorded_error is not null
      then 'Callback processing error recorded' end) as review_reason
  from public.mpesa_callback_queue q
  where q.business_id='BIZ-A1C8E7FBD382' and q.trans_amount=3320
    and q.created_at>=date '2026-12-01'
), results as (
  select 'CLIENT LOAN'::text as section,t.full_name::text as client,
    l.loan_no::text as loan_no,l.status::text as loan_status,
    l.outstanding_balance::numeric as balance_kes,null::numeric as payment_kes,
    null::text as receipt_last_four,null::boolean as payment_still_in_suspense,
    null::boolean as paybill_account_matches_client_id,null::text as reason
  from target t left join public.loans l
    on l.business_id=t.business_id and l.client_id=t.id
  union all
  select 'MPESA KES 3320',t.full_name,null,null,null,p.trans_amount,
    right(p.trans_id,4),not p.confirmed and not p.dismissed,
    length(regexp_replace(coalesce(t.id_number,''),'[^0-9]','','g'))>0
      and regexp_replace(coalesce(p.bill_ref_number,''),'[^0-9]','','g')
        =regexp_replace(coalesce(t.id_number,''),'[^0-9]','','g'),p.review_reason
  from payments p left join target t on t.business_id=p.business_id
  union all
  select 'MANUAL KES 3320',t.full_name,null,null,null,u.amount,
    right(u.mpesa_reference,4),not u.resolved and not u.dismissed,null,null
  from public.unmatched_payments u left join target t on t.business_id=u.business_id
  where u.business_id='BIZ-A1C8E7FBD382' and u.amount=3320
    and u.created_at>=date '2026-12-01'
  union all
  select 'OPEN FEE',t.full_name,l.loan_no,null,
    c.amount-c.amount_paid,null,null,null,null,
    c.charge_type||' / '||c.status
  from public.nyilora_charges c join target t
    on t.id=c.client_id and t.business_id=c.business_id
  left join public.loans l on l.id=c.loan_id and l.business_id=c.business_id
  where c.charge_type in ('registration_fee','processing_fee')
    and c.status in ('pending','partially_paid') and c.amount>c.amount_paid
  union all
  select 'AUTO CONFIRM SETTING',null,null,null,null,null,null,
    s.mpesa_auto_confirm,null,null
  from public.loan_settings s where s.business_id='BIZ-A1C8E7FBD382'
)
select * from results order by section,client,loan_no,receipt_last_four;
