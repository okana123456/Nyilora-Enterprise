-- NYILORA ENTERPRISE ONLY. One-time historical cash-fee reconciliation.
-- The owner confirmed that all 49 open standard fees (KES 17,000) were
-- collected in cash. This records those previously unrecorded cash receipts.
-- It does not move money, create M-Pesa payments, or reduce loan balances.
-- Run the ENTIRE file once in Nyilora's Supabase SQL Editor. Every check is
-- inside one transaction; an error rolls back all changes.
begin;
do $$
declare
  v_business constant text := 'BIZ-A1C8E7FBD382';
  v_actor uuid;
  v_charge public.nyilora_charges%rowtype;
  v_receipt uuid;
  v_reference text;
  v_income_code text;
  v_income_name text;
  v_loan_paid_before numeric;
  v_loan_balance_before numeric;
  v_count integer := 0;
  v_total numeric := 0;
  v_journal_rows integer;
begin
  perform pg_advisory_xact_lock(hashtext('nyilora-enterprise-cash-fees-20261208'));

  select s.id into v_actor from public.loan_staff s
    where s.business_id=v_business and s.is_active
      and 'admin'=any(regexp_split_to_array(lower(coalesce(s.role,'')),'\s*,\s*'))
    order by s.created_at,s.id limit 1;
  if v_actor is null then
    raise exception 'No active Nyilora administrator exists to record the owner-attested correction';
  end if;

  -- Hold the exact open-fee rows through validation and settlement so a
  -- concurrent staff payment cannot be recorded between those steps.
  perform 1 from public.nyilora_charges c
    where c.business_id=v_business and c.source='system'
      and c.charge_type in ('registration_fee','processing_fee')
      and c.status in ('pending','partially_paid') and c.amount>c.amount_paid
    order by c.id for update;

  if (select count(*) from public.nyilora_charges c
      where c.business_id=v_business and c.source='system'
        and c.charge_type='processing_fee' and c.status='pending'
        and c.amount=500 and c.amount_paid=0)<>24
    or (select count(*) from public.nyilora_charges c
      where c.business_id=v_business and c.source='system'
        and c.charge_type='registration_fee' and c.status='pending'
        and c.amount=200 and c.amount_paid=0)<>25
    or exists(select 1 from public.nyilora_charges c
      where c.business_id=v_business
        and c.charge_type in ('registration_fee','processing_fee')
        and c.status in ('pending','partially_paid') and c.amount>c.amount_paid
        and not (c.source='system' and c.status='pending' and c.amount_paid=0
          and ((c.charge_type='processing_fee' and c.amount=500)
            or (c.charge_type='registration_fee' and c.amount=200)))) then
    raise exception 'Open-fee inventory changed from 24 processing + 25 registration; nothing was settled';
  end if;
  if exists(select 1 from public.nyilora_charges c
      where c.business_id=v_business and c.source='system'
        and c.charge_type in ('registration_fee','processing_fee')
        and c.status='pending' and c.amount_paid=0
        and (exists(select 1 from public.nyilora_charge_receipts r
          where r.business_id=c.business_id and r.charge_id=c.id)
          or exists(select 1 from public.nyilora_suspense_fee_allocations a
            where a.business_id=c.business_id and a.charge_id=c.id))) then
    raise exception 'An open fee already has a recorded receipt or Suspense allocation';
  end if;
  if exists(select 1 from public.nyilora_charges c
      where c.business_id=v_business and c.source='system'
        and c.charge_type in ('registration_fee','processing_fee')
        and c.status='pending' and c.amount_paid=0 and c.loan_id is not null
        and exists(select 1 from public.loan_repayments r
          where r.business_id=c.business_id and r.loan_id=c.loan_id
            and (case when c.charge_type='processing_fee'
              then r.processing_fee_portion else r.registration_fee_portion end)>0)) then
    raise exception 'A pending fee has money recorded in a loan repayment';
  end if;
  if exists(select 1 from public.nyilora_domain_audit a
      where a.business_id=v_business
        and a.action='owner_attested_bulk_cash_fees_20261208') then
    raise exception 'This bulk cash-fee correction has already been applied';
  end if;

  select coalesce(sum(l.total_paid),0),coalesce(sum(l.outstanding_balance),0)
    into v_loan_paid_before,v_loan_balance_before from public.loans l
    where l.business_id=v_business;

  for v_charge in select c.* from public.nyilora_charges c
      where c.business_id=v_business and c.source='system'
        and c.charge_type in ('registration_fee','processing_fee')
        and c.status='pending' and c.amount_paid=0
        and ((c.charge_type='processing_fee' and c.amount=500)
          or (c.charge_type='registration_fee' and c.amount=200))
      order by c.id for update
  loop
    if not exists(select 1 from public.loan_clients cl
        where cl.business_id=v_business and cl.id=v_charge.client_id
          and cl.branch_id=v_charge.branch_id) then
      raise exception 'Charge % has no matching client and branch',v_charge.id;
    end if;
    if v_charge.loan_id is not null and not exists(select 1 from public.loans l
        where l.business_id=v_business and l.id=v_charge.loan_id
          and l.client_id=v_charge.client_id and l.branch_id=v_charge.branch_id) then
      raise exception 'Charge % does not match its linked loan',v_charge.id;
    end if;
    v_income_code:=case when v_charge.charge_type='processing_fee' then '4020' else '4030' end;
    v_income_name:=case when v_charge.charge_type='processing_fee'
      then 'Processing Fee Income' else 'Registration Fee Income' end;

    -- Older charges may lack the accrual journal. Add it only when entirely
    -- absent; never overwrite an unexpected or partly posted journal.
    select count(*) into v_journal_rows from public.nyilora_accounting_entries e
      where e.business_id=v_business and e.source_table='nyilora_charges'
        and e.source_id=v_charge.id::text
        and e.entry_key in ('charge_receivable','charge_income');
    if v_journal_rows=0 then
      insert into public.nyilora_accounting_entries
        (business_id,branch_id,entry_date,account_code,account_name,account_type,
         debit,credit,description,source_table,source_id,entry_key,loan_id,created_by)
      values
        (v_business,v_charge.branch_id,v_charge.charge_date,
          '1150','Client Charges Receivable','asset',v_charge.amount,0,
          'Historical fee accrual '||v_charge.id,
          'nyilora_charges',v_charge.id::text,'charge_receivable',v_charge.loan_id,v_actor),
        (v_business,v_charge.branch_id,v_charge.charge_date,
          v_income_code,v_income_name,'income',0,v_charge.amount,
          'Historical fee accrual '||v_charge.id,
          'nyilora_charges',v_charge.id::text,'charge_income',v_charge.loan_id,v_actor);
    elsif v_journal_rows<>2 then
      raise exception 'Charge % has an incomplete accrual journal',v_charge.id;
    end if;
    if not exists(select 1 from public.nyilora_accounting_entries e
        where e.business_id=v_business and e.source_table='nyilora_charges'
          and e.source_id=v_charge.id::text and e.entry_key='charge_receivable'
          and e.account_code='1150' and e.debit=v_charge.amount and e.credit=0)
      or not exists(select 1 from public.nyilora_accounting_entries e
        where e.business_id=v_business and e.source_table='nyilora_charges'
          and e.source_id=v_charge.id::text and e.entry_key='charge_income'
          and e.account_code=v_income_code and e.credit=v_charge.amount and e.debit=0) then
      raise exception 'Charge % accrual amount is inconsistent',v_charge.id;
    end if;

    v_reference:='HIST-CASH-20261208-'||v_charge.id::text;
    if exists(select 1 from public.nyilora_charge_receipts r
        where r.business_id=v_business and upper(r.payment_reference)=upper(v_reference))
      or exists(select 1 from public.loan_repayments r
        where r.business_id=v_business
          and (upper(r.payment_reference)=upper(v_reference)
            or upper(r.receipt_no)=upper(v_reference)))
      or exists(select 1 from public.mpesa_callback_queue q
        where q.business_id=v_business and upper(q.trans_id)=upper(v_reference)) then
      raise exception 'Historical cash reference already exists for charge %',v_charge.id;
    end if;
    insert into public.nyilora_charge_receipts
      (business_id,branch_id,charge_id,amount,payment_method,payment_reference,recorded_by)
    values(v_business,v_charge.branch_id,v_charge.id,v_charge.amount,'cash',
      v_reference,v_actor) returning id into v_receipt;
    update public.nyilora_charges
      set amount_paid=amount,status='paid',settled_at=now(),settled_by=v_actor,
        settlement_note='Owner confirmed historical cash collection; batch 2026-12-08',
        updated_at=now()
      where id=v_charge.id and business_id=v_business;
    if v_charge.loan_id is not null then
      if v_charge.charge_type='processing_fee' then
        update public.loans set processing_fee_paid=least(processing_fee,
          greatest(coalesce(processing_fee_paid,0),v_charge.amount)),updated_at=now()
        where id=v_charge.loan_id and business_id=v_business;
      else
        update public.loans set registration_fee_paid=least(registration_fee_due,
          greatest(coalesce(registration_fee_paid,0),v_charge.amount)),updated_at=now()
        where id=v_charge.loan_id and business_id=v_business;
      end if;
    end if;
    insert into public.nyilora_accounting_entries
      (business_id,branch_id,entry_date,account_code,account_name,account_type,
       debit,credit,description,source_table,source_id,entry_key,loan_id,created_by)
    values
      (v_business,v_charge.branch_id,(now() at time zone 'Africa/Nairobi')::date,
        '1000','Cash','asset',v_charge.amount,0,
        'Owner-confirmed historical cash fee '||v_reference,
        'nyilora_charge_receipts',v_receipt::text,'cash_received',v_charge.loan_id,v_actor),
      (v_business,v_charge.branch_id,(now() at time zone 'Africa/Nairobi')::date,
        '1150','Client Charges Receivable','asset',0,v_charge.amount,
        'Owner-confirmed historical cash fee '||v_reference,
        'nyilora_charge_receipts',v_receipt::text,'charge_receivable',v_charge.loan_id,v_actor);
    insert into public.nyilora_domain_audit
      (business_id,branch_id,actor_staff_id,action,entity_type,entity_id,old_value,new_value)
    values(v_business,v_charge.branch_id,v_actor,
      'owner_attested_bulk_cash_fees_20261208','nyilora_charges',v_charge.id::text,
      jsonb_build_object('status',v_charge.status,'amount_paid',v_charge.amount_paid),
      jsonb_build_object('status','paid','amount_paid',v_charge.amount,
        'method','cash','receipt_id',v_receipt,'attested_by_owner',true));
    v_count:=v_count+1;
    v_total:=v_total+v_charge.amount;
  end loop;

  if v_count<>49 or v_total<>17000
    or (select count(*) from public.nyilora_domain_audit a
      where a.business_id=v_business
        and a.action='owner_attested_bulk_cash_fees_20261208')<>49
    or exists(select 1 from public.nyilora_charges c
      where c.business_id=v_business and c.source='system'
        and c.charge_type in ('registration_fee','processing_fee')
        and c.status in ('pending','partially_paid') and c.amount>c.amount_paid)
    or (select coalesce(sum(l.total_paid),0) from public.loans l
      where l.business_id=v_business)<>v_loan_paid_before
    or (select coalesce(sum(l.outstanding_balance),0) from public.loans l
      where l.business_id=v_business)<>v_loan_balance_before
    or (select coalesce(sum(r.amount),0) from public.nyilora_charge_receipts r
      where r.business_id=v_business
        and r.payment_reference like 'HIST-CASH-20261208-%')<>17000
    or (select coalesce(sum(e.debit),0) from public.nyilora_accounting_entries e
      where e.business_id=v_business and e.source_table='nyilora_charge_receipts'
        and e.entry_key='cash_received'
        and e.description like 'Owner-confirmed historical cash fee HIST-CASH-20261208-%')<>17000
    or (select coalesce(sum(e.credit),0) from public.nyilora_accounting_entries e
      where e.business_id=v_business and e.source_table='nyilora_charge_receipts'
        and e.entry_key='charge_receivable'
        and e.description like 'Owner-confirmed historical cash fee HIST-CASH-20261208-%')<>17000 then
    raise exception 'Cash-fee reconciliation did not balance; all changes rolled back';
  end if;
end $$;
commit;

select c.charge_type,count(*) as charges_marked_paid,
  coalesce(sum(r.amount),0) as cash_recorded_kes,
  count(*) filter(where c.status<>'paid' or c.amount_paid<>c.amount)
    as unsettled_after_batch
from public.nyilora_charge_receipts r
join public.nyilora_charges c on c.id=r.charge_id and c.business_id=r.business_id
where r.business_id='BIZ-A1C8E7FBD382'
  and r.payment_reference like 'HIST-CASH-20261208-%'
group by c.charge_type order by c.charge_type;
