-- The initial charge checks and journal were limited to the placeholder
-- BIZ-NYILORA company. Keep new fee charges working for every real company.
begin;

create or replace function public.nyilora_check_new_charge()
returns trigger language plpgsql set search_path=public as $$
begin
  if new.status<>'pending' or new.amount_paid<>0 then
    raise exception 'New charges must start pending with zero paid';
  end if;
  if not exists(select 1 from public.loan_clients c where c.id=new.client_id
    and c.business_id=new.business_id and c.branch_id=new.branch_id) then
    raise exception 'Charge client is outside its business or branch';
  end if;
  if new.loan_id is not null and not exists(select 1 from public.loans l
    where l.id=new.loan_id and l.client_id=new.client_id
      and l.business_id=new.business_id and l.branch_id=new.branch_id) then
    raise exception 'Charge loan does not match client';
  end if;
  return new;
end $$;

create or replace function public.nyilora_post_new_charge_journal()
returns trigger language plpgsql security definer set search_path=public as $$
declare v_code text; v_name text;
begin
  v_code:=case new.charge_type when 'processing_fee' then '4020'
    when 'registration_fee' then '4030' when 'penalty' then '4010' else '4040' end;
  v_name:=case new.charge_type when 'processing_fee' then 'Processing Fee Income'
    when 'registration_fee' then 'Registration Fee Income'
    when 'penalty' then 'Penalty Income' else 'Other Charges Income' end;
  insert into public.nyilora_accounting_entries
    (business_id,branch_id,entry_date,account_code,account_name,account_type,
     debit,credit,description,source_table,source_id,entry_key,loan_id,created_by)
  values
    (new.business_id,new.branch_id,new.charge_date,'1150','Client Charges Receivable','asset',
      new.amount,0,new.description,'nyilora_charges',new.id::text,'charge_receivable',new.loan_id,new.created_by),
    (new.business_id,new.branch_id,new.charge_date,v_code,v_name,'income',
      0,new.amount,new.description,'nyilora_charges',new.id::text,'charge_income',new.loan_id,new.created_by)
  on conflict (business_id,source_table,source_id,entry_key) do nothing;
  return new;
end $$;

revoke all on function public.nyilora_check_new_charge(),
  public.nyilora_post_new_charge_journal() from public,anon,authenticated;
commit;
