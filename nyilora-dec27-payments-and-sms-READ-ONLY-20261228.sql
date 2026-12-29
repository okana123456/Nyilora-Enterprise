-- READ ONLY. Run in Nyilora's Supabase SQL Editor.
-- Kenya date 27 Dec 2026. Shows payment and SMS state without full IDs, phones or receipts.
with clients as (
  select c.id,c.business_id,c.full_name,c.id_number
  from public.loan_clients c
  where c.business_id='BIZ-A1C8E7FBD382'
    and (c.full_name ilike '%maryline%'
      or c.full_name ilike '%eunice%'
      or c.full_name ilike '%susan%')
), day_repayments as (
  select r.*,l.client_id,l.loan_no
  from public.loan_repayments r
  join public.loans l on l.id=r.loan_id and l.business_id=r.business_id
  where r.business_id='BIZ-A1C8E7FBD382'
    and ((r.payment_date >= '2026-12-26 21:00:00+00'::timestamptz
      and r.payment_date < '2026-12-27 21:00:00+00'::timestamptz)
      or (r.created_at >= '2026-12-26 21:00:00+00'::timestamptz
      and r.created_at < '2026-12-27 21:00:00+00'::timestamptz))
), day_callbacks as (
  select q.* from public.mpesa_callback_queue q
  where q.business_id='BIZ-A1C8E7FBD382'
    and q.created_at >= '2026-12-26 21:00:00+00'::timestamptz
    and q.created_at < '2026-12-27 21:00:00+00'::timestamptz
)
select 'CLIENT' as section,c.full_name as client,null::text as receipt_last_four,
  null::numeric as amount_kes,null::timestamptz as event_at,
  null::text as loan_no,
  jsonb_build_object('client_records',count(*),
    'active_loans',(select count(*) from public.loans l
      where l.client_id=c.id and l.business_id=c.business_id and l.status='active')) as details
from clients c group by c.id,c.business_id,c.full_name
union all
select 'REPAYMENT',c.full_name,right(coalesce(r.payment_reference,r.receipt_no,''),4),
  r.amount,r.payment_date,r.loan_no,
  jsonb_build_object('to_loan',r.loan_portion,'recorded_at',r.created_at,
    'sms_status',coalesce(m.status,'NO SMS ROW'),'sms_queued_at',m.queued_at,
    'sms_sent_at',m.sent_at,'sms_attempts',m.attempts,
    'sms_provider_error_present',nullif(coalesce(m.provider_error,''),'') is not null,
    'balance_stamped',r.sms_balance_after) as details
from day_repayments r join clients c on c.id=r.client_id
left join public.nyilora_sms_outbox m on m.repayment_id=r.id and m.business_id=r.business_id
union all
select 'CALLBACK',coalesce(c.full_name,'NO MATCH TO LISTED CLIENT'),right(q.trans_id,4),
  q.trans_amount,q.created_at,l.loan_no,
  jsonb_build_object('confirmed',q.confirmed,'dismissed',q.dismissed,
    'loan_linked',q.loan_id is not null,'repayment_linked',q.repayment_id is not null,
    'review_reason',left(coalesce(q.review_reason,''),150),
    'recorded_error_present',nullif(coalesce(q.recorded_error,''),'') is not null) as details
from day_callbacks q
left join clients c on c.business_id=q.business_id
  and regexp_replace(coalesce(c.id_number,''),'[^0-9]','','g')=
      regexp_replace(coalesce(q.bill_ref_number,''),'[^0-9]','','g')
  and nullif(regexp_replace(coalesce(c.id_number,''),'[^0-9]','','g'),'') is not null
left join public.loans l on l.id=q.loan_id and l.business_id=q.business_id
union all
select 'DAY TOTAL',null,null,coalesce(sum(r.amount),0),null,null,
  jsonb_build_object('repayments',count(*),
    'sms_sent',count(*) filter (where m.status='sent'),
    'sms_queued',count(*) filter (where m.status='queued'),
    'sms_failed',count(*) filter (where m.status='failed'),
    'sms_blocked',count(*) filter (where m.status='blocked_no_credit'),
    'sms_unknown',count(*) filter (where m.status='delivery_unknown'),
    'no_sms_row',count(*) filter (where m.id is null),
    'callbacks',(select count(*) from day_callbacks),
    'unconfirmed_callbacks',(select count(*) from day_callbacks q where not q.confirmed))
from day_repayments r
left join public.nyilora_sms_outbox m on m.repayment_id=r.id and m.business_id=r.business_id
union all
select 'SMS WALLET',null,null,null,null,null,
  jsonb_build_object('credits_remaining',w.credits_remaining,'sender_id',w.sender_id)
from public.nyilora_sms_wallets w where w.business_id='BIZ-A1C8E7FBD382'
order by section,client,event_at;
