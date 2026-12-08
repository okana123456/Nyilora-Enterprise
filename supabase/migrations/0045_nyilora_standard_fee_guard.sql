-- Standard fees are created from loan applications. A payment may settle
-- either fee in parts; staff must not create an extra fee charge for that purpose.
begin;
create or replace function public.nyilora_reject_manual_standard_fee()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.source='manual' and new.charge_type in ('registration_fee','processing_fee') then
    raise exception 'Registration and processing fees are created from the loan application. Match partial payments to the existing charge instead.';
  end if;
  return new;
end $$;
revoke all on function public.nyilora_reject_manual_standard_fee() from public,anon,authenticated;
drop trigger if exists nyilora_reject_manual_standard_fee_trg on public.nyilora_charges;
create trigger nyilora_reject_manual_standard_fee_trg
before insert on public.nyilora_charges
for each row execute function public.nyilora_reject_manual_standard_fee();
commit;
select exists(select 1 from pg_trigger
  where tgname='nyilora_reject_manual_standard_fee_trg' and not tgisinternal)
  as manual_standard_fee_guard_present;
