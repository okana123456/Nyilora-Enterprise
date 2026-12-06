-- Read-only. Run in the NYILORA Supabase SQL Editor, not Bripta.
-- Returns counts only: no client names, national IDs, phone numbers, or receipts.
with pending_queue as (
  select q.id, q.business_id, q.bill_ref_number, q.trans_amount,
         q.created_at, q.review_reason, q.recorded_error
  from public.mpesa_callback_queue q
  where coalesce(q.confirmed,false)=false
    and coalesce(q.dismissed,false)=false
    and q.repayment_id is null
    and not exists (
      select 1 from public.loan_repayments r
      where r.business_id=q.business_id
        and (upper(r.payment_reference)=upper(q.trans_id)
          or upper(r.receipt_no)=upper(q.trans_id))
    )
), inspected as (
  select q.*, coalesce(s.mpesa_auto_confirm,false) as auto_confirm,
         matches.client_count, matches.client_id,
         active_loans.active_loan_count, fees.open_fee_count
  from pending_queue q
  left join public.loan_settings s on s.business_id=q.business_id
  left join lateral (
    select count(*)::integer as client_count,
           (array_agg(c.id))[1] as client_id
    from public.loan_clients c
    where c.business_id=q.business_id
      and length(regexp_replace(coalesce(q.bill_ref_number,''),'[^0-9]','','g')) between 5 and 20
      and regexp_replace(coalesce(c.id_number,''),'[^0-9]','','g') =
          regexp_replace(coalesce(q.bill_ref_number,''),'[^0-9]','','g')
  ) matches on true
  left join lateral (
    select count(*)::integer as active_loan_count
    from public.loans l
    where l.business_id=q.business_id and l.client_id=matches.client_id
      and l.status='active' and l.outstanding_balance>0
  ) active_loans on true
  left join lateral (
    select count(*)::integer as open_fee_count
    from public.nyilora_charges ch
    where ch.business_id=q.business_id and ch.client_id=matches.client_id
      and ch.charge_type in ('registration_fee','processing_fee')
      and ch.status in ('pending','partially_paid')
  ) fees on true
), classified as (
  select business_id, trans_amount, created_at, review_reason, recorded_error,
    case
      when recorded_error is not null and trim(recorded_error)<>''
        then 'Callback recorded an error'
      when client_count=0 then 'Paybill account does not match a saved client ID'
      when client_count>1 then 'Same ID matches more than one client'
      when active_loan_count>1 then 'Client has multiple active loans'
      when not auto_confirm then 'Automatic confirmation switched off'
      when trans_amount in (200,500,700) and open_fee_count>0
        then 'Fee-sized payment held for staff choice'
      when active_loan_count=0 then 'No active loan with a balance'
      else 'Should have auto-applied: investigate callback failure or old deployment'
    end as reason
  from inspected
), summary as (
  select business_id, 'M-Pesa callback queue'::text as source, reason,
         count(*)::bigint as payments, sum(trans_amount)::numeric(16,2) as total_kes,
         max(created_at) as latest_received,
         count(*) filter (where review_reason is not null)::bigint as rows_with_review_reason
  from classified group by business_id, reason
  union all
  select u.business_id, 'Manual/unmatched register'::text,
         'Separate Suspense record; check source and intended purpose'::text,
         count(*)::bigint, sum(u.amount)::numeric(16,2), max(u.created_at), 0::bigint
  from public.unmatched_payments u
  where coalesce(u.resolved,false)=false
    and coalesce(u.dismissed,false)=false
    and u.repayment_id is null
    and not exists (
      select 1 from public.loan_repayments r
      where r.business_id=u.business_id
        and (upper(r.payment_reference)=upper(u.mpesa_reference)
          or upper(r.receipt_no)=upper(u.mpesa_reference))
    )
  group by u.business_id
)
select business_id, source, reason, payments, total_kes, latest_received,
       rows_with_review_reason
from summary
order by business_id, payments desc, source, reason;
