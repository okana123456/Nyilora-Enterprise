-- READ ONLY. Run in Nyilora's Supabase SQL Editor.
-- Checks the exact rollover rows and whether the live function uses the saved grace period.
with target as (
  select l.id, l.business_id
  from public.loans l
  where l.business_id='BIZ-A1C8E7FBD382' and l.loan_no='630605'
), f as (
  select pg_get_functiondef('public.nyilora_apply_my_rollover_penalties()'::regprocedure) as body
)
select 'ROLLOVER FUNCTION' as section, null::text as record_id,
  jsonb_build_object(
    'uses_hardcoded_two_days', body ~* 'maturity_date\s*\+\s*2',
    'uses_company_grace', body ilike '%default_grace_period%',
    'uses_product_grace', body ilike '%grace_period_days%',
    'uses_current_business', body ilike '%v_actor.business_id%'
  ) as details from f
union all
select 'SCHEDULE', s.id::text,
  jsonb_build_object('no',s.installment_no,'due',s.due_date,'total_due',s.total_due,
    'total_paid',s.total_paid,'principal_paid',s.principal_paid,'interest_paid',s.interest_paid,
    'status',s.status,'penalty_charged',s.penalty_charged)
from public.loan_schedules s join target t on t.id=s.loan_id and t.business_id=s.business_id
union all
select 'PENALTY', p.id::text,
  jsonb_build_object('amount',p.penalty_amount,'date',p.date_charged,'waived',p.is_waived)
from public.loan_penalties p join target t on t.id=p.loan_id and t.business_id=p.business_id
union all
select 'CHARGE', c.id::text,
  jsonb_build_object('amount',c.amount,'paid',c.amount_paid,'status',c.status,'source',c.source)
from public.nyilora_charges c join target t on t.id=c.loan_id and t.business_id=c.business_id
where c.charge_type='penalty'
union all
select 'PENALTY JOURNAL', e.id::text,
  jsonb_build_object('account',e.account_code,'debit',e.debit,'credit',e.credit,
    'source',e.source_table,'source_id',e.source_id,'entry_key',e.entry_key)
from public.nyilora_accounting_entries e join target t on t.id=e.loan_id and t.business_id=e.business_id
where e.source_table in ('nyilora_charges','loan_penalties')
union all
select 'SMS', m.id::text,
  jsonb_build_object('status',m.status,'sent_at',m.sent_at,'repayment_balance_after',r.sms_balance_after)
from public.nyilora_sms_outbox m join target t on t.id=m.loan_id and t.business_id=m.business_id
left join public.loan_repayments r on r.id=m.repayment_id and r.business_id=m.business_id
where m.created_at >= '2026-12-24'::timestamptz
order by section,record_id;
