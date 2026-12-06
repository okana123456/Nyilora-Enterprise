-- Read-only. Run in Nyilora's Supabase SQL Editor.
-- No complete receipt, account number, national ID, name, or phone is returned.
with q as (
  select q.id,q.business_id,q.trans_id,q.trans_amount,q.created_at,
         q.confirmed,q.dismissed,q.repayment_id,q.loan_id,
         regexp_replace(coalesce(q.bill_ref_number,''),'[^0-9]','','g') as account_digits
  from public.mpesa_callback_queue q
  where q.created_at >= now()-interval '45 days'
), evaluated as (
  select q.*,
    (select count(*) from public.loan_clients c
      where c.business_id=q.business_id
        and regexp_replace(coalesce(c.id_number,''),'[^0-9]','','g')=q.account_digits
        and length(q.account_digits) between 5 and 20) as same_business_id_matches,
    (select count(*) from public.loan_clients c
      where c.business_id<>q.business_id
        and regexp_replace(coalesce(c.id_number,''),'[^0-9]','','g')=q.account_digits
        and length(q.account_digits) between 5 and 20) as other_business_id_matches,
    (select count(*) from public.loan_clients c
      where c.business_id=q.business_id and length(q.account_digits)>=9
        and right(regexp_replace(coalesce(c.phone,''),'[^0-9]','','g'),9)=right(q.account_digits,9)) as phone_matches,
    (select count(*) from public.loan_clients c
      where c.business_id=q.business_id and length(q.account_digits)>=5
        and regexp_replace(coalesce(c.guarantor_id_number,''),'[^0-9]','','g')=q.account_digits) as guarantor_id_matches,
    (select count(*) from public.loan_clients c
      where c.business_id=q.business_id and length(q.account_digits)>=5
        and ltrim(regexp_replace(coalesce(c.id_number,''),'[^0-9]','','g'),'0')=ltrim(q.account_digits,'0')
        and regexp_replace(coalesce(c.id_number,''),'[^0-9]','','g')<>q.account_digits) as leading_zero_matches,
    (select count(*) from public.loans l
      where l.business_id=q.business_id and length(q.account_digits)>=5
        and regexp_replace(coalesce(l.loan_no,''),'[^0-9]','','g')=q.account_digits) as loan_number_matches,
    case when r.id is null then null
      when r.notes ilike 'Auto-confirmed via Daraja%' then 'automatic'
      when r.notes ilike 'Matched from suspense%' then 'staff matched from suspense'
      else 'other recorded payment' end as repayment_origin
  from q
  left join public.loan_repayments r on r.id=q.repayment_id and r.business_id=q.business_id
), active_pending as (
  select * from evaluated e
  where not e.confirmed and not e.dismissed and e.repayment_id is null
    and not exists (select 1 from public.loan_repayments r
      where r.business_id=e.business_id
        and (upper(r.payment_reference)=upper(e.trans_id)
          or upper(r.receipt_no)=upper(e.trans_id)))
), historical as (
  select business_id,repayment_origin,
    case when same_business_id_matches=1 then 'account matched saved borrower ID'
      when same_business_id_matches>1 then 'duplicate borrower ID in company'
      else 'account did not match saved borrower ID' end as account_result,
    count(*)::bigint as payments,sum(trans_amount)::numeric(16,2) as total_kes
  from evaluated
  where repayment_origin is not null
  group by business_id,repayment_origin,account_result
)
select 'CURRENT SUSPENSE'::text as section,p.business_id,
       right(p.trans_id,4) as receipt_last_four,
       p.trans_amount as amount_kes,p.created_at as received_at,
       concat('account digits=',length(p.account_digits),
         '; same-business ID=',p.same_business_id_matches,
         '; other-business ID=',p.other_business_id_matches,
         '; phone=',p.phone_matches,
         '; guarantor ID=',p.guarantor_id_matches,
         '; loan no=',p.loan_number_matches,
         '; leading-zero variant=',p.leading_zero_matches) as finding,
       1::bigint as payments
from active_pending p
union all
select 'PAST 45 DAYS'::text,h.business_id,null::text,h.total_kes,null::timestamptz,
       h.repayment_origin||': '||h.account_result,h.payments
from historical h
order by section,received_at desc nulls last,finding;
