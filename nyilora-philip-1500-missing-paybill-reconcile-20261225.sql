-- NYILORA ONLY. Run once in Nyilora's Supabase SQL Editor after confirming
-- receipt ULODD6V3UW on Nyilora's own Paybill statement.
-- The whole transaction rolls back if the receipt or loan has changed.
begin;

do $$
declare
  v_client public.loan_clients%rowtype;
  v_loan public.loans%rowtype;
  v_schedule public.loan_schedules%rowtype;
  v_repayment_id uuid;
  v_count integer;
  v_schedule_due numeric(16,2);
  v_schedule_paid numeric(16,2);
  v_repayment_paid numeric(16,2);
  v_remaining numeric(16,2):=1500;
  v_apply numeric(16,2);
  v_interest numeric(16,2);
  v_arrears numeric(16,2);
  v_oldest_due date;
  v_today date:=(now() at time zone 'Africa/Nairobi')::date;
  v_received_at timestamptz:='2026-12-24 10:54:00+03'::timestamptz;
begin
  select count(*) into v_count from public.loan_clients c
  where c.business_id='BIZ-A1C8E7FBD382'
    and regexp_replace(coalesce(c.id_number,''),'[^0-9]','','g')='25245894';
  if v_count<>1 then raise exception 'Expected exactly one Philip client, found %',v_count; end if;
  select * into v_client from public.loan_clients c
  where c.business_id='BIZ-A1C8E7FBD382'
    and regexp_replace(coalesce(c.id_number,''),'[^0-9]','','g')='25245894'
  for update;
  if v_client.full_name not ilike '%philip%odiko%' then
    raise exception 'Client name changed; review before reconciling';
  end if;

  select count(*) into v_count from public.loans l
  where l.business_id=v_client.business_id and l.client_id=v_client.id
    and l.loan_no='427950' and l.status='active';
  if v_count<>1 then raise exception 'Expected one active loan 427950, found %',v_count; end if;
  select * into v_loan from public.loans l
  where l.business_id=v_client.business_id and l.client_id=v_client.id
    and l.loan_no='427950' and l.status='active' for update;
  if v_loan.total_payable is distinct from 6000
    or v_loan.total_paid is distinct from 1500
    or v_loan.outstanding_balance is distinct from 4500 then
    raise exception 'Loan balance changed since audit; no correction made';
  end if;
  if (select count(*) from public.loans l where l.business_id=v_client.business_id
      and l.client_id=v_client.id and l.status='active')<>1 then
    raise exception 'Client now has more than one active loan';
  end if;
  if exists(select 1 from public.nyilora_charges ch
    where ch.business_id=v_loan.business_id and ch.client_id=v_client.id
      and ch.status in ('pending','partially_paid')
      and ch.charge_type in ('registration_fee','processing_fee')
      and (ch.loan_id is null or ch.loan_id=v_loan.id)
      and ch.amount>ch.amount_paid) then
    raise exception 'An open fee now needs allocation review';
  end if;

  if exists(select 1 from public.loan_repayments r where r.business_id=v_loan.business_id
      and (upper(coalesce(r.payment_reference,''))='ULODD6V3UW'
        or upper(r.receipt_no)='ULODD6V3UW'))
    or exists(select 1 from public.mpesa_callback_queue q where upper(q.trans_id)='ULODD6V3UW')
    or exists(select 1 from public.unmatched_payments u where upper(u.mpesa_reference)='ULODD6V3UW')
    or exists(select 1 from public.nyilora_unrouted_callbacks x where upper(x.trans_id)='ULODD6V3UW')
    or exists(select 1 from public.nyilora_suspense_fee_matches m where upper(m.payment_reference)='ULODD6V3UW')
    or exists(select 1 from public.nyilora_charge_receipts cr where upper(cr.payment_reference)='ULODD6V3UW')
    or exists(select 1 from public.nyilora_excess_ledger e where upper(coalesce(e.payment_reference,''))='ULODD6V3UW') then
    raise exception 'Receipt is already recorded or pending review; no correction made';
  end if;

  select coalesce(sum(s.total_due),0),coalesce(sum(s.total_paid),0),count(*)
    into v_schedule_due,v_schedule_paid,v_count
  from public.loan_schedules s where s.loan_id=v_loan.id and s.business_id=v_loan.business_id
    and s.status<>'superseded';
  select coalesce(sum(r.loan_portion),0) into v_repayment_paid
    from public.loan_repayments r where r.loan_id=v_loan.id and r.business_id=v_loan.business_id;
  if v_count=0 or v_schedule_due<>6000 or v_schedule_paid<>1500 or v_repayment_paid<>1500
    or exists(select 1 from public.loan_schedules s where s.loan_id=v_loan.id
      and s.status='superseded') then
    raise exception 'Loan repayment or installment schedule differs from the audited state';
  end if;

  v_interest:=round(1500*coalesce(v_loan.total_interest,0)/v_loan.total_payable,2);
  insert into public.loan_repayments
    (business_id,branch_id,loan_id,receipt_no,amount,payment_method,payment_reference,
     payment_date,mpesa_confirmed,principal_portion,interest_portion,penalty_portion,
     registration_fee_portion,processing_fee_portion,loan_portion,credit_portion,notes)
  values
    (v_loan.business_id,v_loan.branch_id,v_loan.id,'ULODD6V3UW',1500,'mpesa','ULODD6V3UW',
     v_received_at,true,1500-v_interest,v_interest,0,0,0,1500,0,
     'Paybill statement verified; manual recovery of missing 24 Dec Daraja callback. Applied to loan 427950.')
  returning id into v_repayment_id;

  for v_schedule in
    select s.* from public.loan_schedules s where s.loan_id=v_loan.id
      and s.business_id=v_loan.business_id and s.status in ('pending','partial','overdue')
    order by s.due_date,s.installment_no for update
  loop
    exit when v_remaining<=0;
    v_apply:=least(v_remaining,greatest(0,v_schedule.total_due-v_schedule.total_paid));
    if v_apply<=0 then continue; end if;
    update public.loan_schedules
    set total_paid=round(v_schedule.total_paid+v_apply,2),
        status=case when v_schedule.total_paid+v_apply>=v_schedule.total_due then 'paid' else 'partial' end,
        paid_at=case when v_schedule.total_paid+v_apply>=v_schedule.total_due then v_received_at else null end,
        updated_at=now()
    where id=v_schedule.id;
    v_remaining:=round(v_remaining-v_apply,2);
  end loop;
  if v_remaining<>0 then raise exception 'Installments cannot absorb the payment'; end if;

  select coalesce(sum(greatest(0,s.total_due-s.total_paid)),0),min(s.due_date)
    into v_arrears,v_oldest_due
  from public.loan_schedules s where s.loan_id=v_loan.id and s.business_id=v_loan.business_id
    and s.status<>'superseded' and s.due_date<v_today and s.total_due>s.total_paid;
  update public.loans
  set total_paid=3000,outstanding_balance=3000,
      arrears_amount=least(3000,v_arrears),
      overdue_days=case when v_oldest_due is null then 0 else greatest(0,v_today-v_oldest_due) end,
      updated_at=now()
  where id=v_loan.id and business_id=v_loan.business_id;

  if (select coalesce(sum(s.total_paid),0) from public.loan_schedules s
      where s.loan_id=v_loan.id and s.business_id=v_loan.business_id)<>3000
    or (exists(select 1 from public.nyilora_sms_outbox o where o.repayment_id=v_repayment_id)
      and (select r.sms_balance_after from public.loan_repayments r where r.id=v_repayment_id) is distinct from 3000)
    or (select coalesce(sum(e.debit),0) from public.nyilora_accounting_entries e
      where e.source_table='loan_repayments' and e.source_id=v_repayment_id::text
        and e.entry_key='receipt')<>1500
    or (select coalesce(sum(e.credit),0) from public.nyilora_accounting_entries e
      where e.source_table='loan_repayments' and e.source_id=v_repayment_id::text
        and e.entry_key in ('principal','interest'))<>1500 then
    raise exception 'Reconciliation verification failed; the whole change was rolled back';
  end if;
end $$;

commit;

select l.loan_no,l.status,l.total_paid,l.outstanding_balance,
  (select coalesce(sum(s.total_paid),0) from public.loan_schedules s where s.loan_id=l.id) as schedule_paid,
  (select count(*) from public.loan_repayments r where r.loan_id=l.id
    and upper(coalesce(r.payment_reference,''))='ULODD6V3UW') as matching_receipts
from public.loans l where l.business_id='BIZ-A1C8E7FBD382' and l.loan_no='427950';
