-- Officers may correct only clients they personally registered and still own,
-- before a loan application or loan exists. Other client edits remain unchanged.
begin;

create or replace function public.nyilora_correct_new_client(
  p_client_id uuid,p_changes jsonb
) returns public.loan_clients
language plpgsql security definer set search_path=public as $$
declare
  v_actor public.loan_staff;
  v_old public.loan_clients;
  v_new public.loan_clients;
  v_allowed text[] := array['full_name','id_number','phone','alternative_phone',
    'email','gender','occupation','monthly_income','address','dob',
    'next_of_kin_name','next_of_kin_phone','next_of_kin_relation',
    'guarantor_name','guarantor_phone','guarantor_id_number'];
begin
  v_actor:=public.nyilora_current_staff();
  if v_actor.id is null or not ('loan_officer'=any(
    regexp_split_to_array(lower(coalesce(v_actor.role,'')),'\s*,\s*')))
    or 'admin'=any(regexp_split_to_array(lower(coalesce(v_actor.role,'')),'\s*,\s*'))
    or 'branch_manager'=any(regexp_split_to_array(lower(coalesce(v_actor.role,'')),'\s*,\s*')) then
    raise exception 'Active loan officer access required';
  end if;
  if p_changes is null or jsonb_typeof(p_changes)<>'object'
    or p_changes='{}'::jsonb
    or exists(select 1 from jsonb_object_keys(p_changes) as keys(key)
      where key<>all(v_allowed)) then
    raise exception 'Only client registration details can be corrected';
  end if;
  select * into v_old from public.loan_clients
  where id=p_client_id and business_id=v_actor.business_id
    and branch_id=v_actor.branch_id
    and created_by=v_actor.id and loan_officer_id=v_actor.id
  for update;
  if v_old.id is null then
    raise exception 'You may correct only a client you registered in your portfolio';
  end if;
  if exists(select 1 from public.loan_applications
      where client_id=v_old.id and business_id=v_old.business_id)
    or exists(select 1 from public.loans
      where client_id=v_old.id and business_id=v_old.business_id) then
    raise exception 'An application or loan exists. Ask a manager to correct this client';
  end if;
  if p_changes ?& v_allowed is false then
    raise exception 'Complete all registration fields before saving';
  end if;
  if nullif(btrim(p_changes->>'full_name'),'') is null
    or nullif(btrim(p_changes->>'id_number'),'') is null
    or nullif(btrim(p_changes->>'phone'),'') is null then
    raise exception 'Name, national ID and phone are required';
  end if;
  if coalesce(p_changes->>'guarantor_name','')<>''
    or coalesce(p_changes->>'guarantor_phone','')<>''
    or coalesce(p_changes->>'guarantor_id_number','')<>'' then
    if nullif(btrim(p_changes->>'guarantor_name'),'') is null
      or nullif(btrim(p_changes->>'guarantor_phone'),'') is null
      or nullif(btrim(p_changes->>'guarantor_id_number'),'') is null then
      raise exception 'Enter all three guarantor details together';
    end if;
  end if;
  if regexp_replace(upper(p_changes->>'id_number'),'[^A-Z0-9]','','g')=
     regexp_replace(upper(coalesce(p_changes->>'guarantor_id_number','')),'[^A-Z0-9]','','g') then
    raise exception 'Client and guarantor cannot have the same national ID';
  end if;
  update public.loan_clients set
    full_name=btrim(p_changes->>'full_name'),
    id_number=btrim(p_changes->>'id_number'),
    phone=btrim(p_changes->>'phone'),
    alternative_phone=nullif(btrim(p_changes->>'alternative_phone'),''),
    email=nullif(btrim(p_changes->>'email'),''),
    gender=nullif(btrim(p_changes->>'gender'),''),
    occupation=nullif(btrim(p_changes->>'occupation'),''),
    monthly_income=coalesce(nullif(p_changes->>'monthly_income','')::numeric,0),
    address=nullif(btrim(p_changes->>'address'),''),
    dob=nullif(p_changes->>'dob','')::date,
    next_of_kin_name=nullif(btrim(p_changes->>'next_of_kin_name'),''),
    next_of_kin_phone=nullif(btrim(p_changes->>'next_of_kin_phone'),''),
    next_of_kin_relation=nullif(btrim(p_changes->>'next_of_kin_relation'),''),
    guarantor_name=nullif(btrim(p_changes->>'guarantor_name'),''),
    guarantor_phone=nullif(btrim(p_changes->>'guarantor_phone'),''),
    guarantor_id_number=nullif(btrim(p_changes->>'guarantor_id_number'),''),
    updated_at=now()
  where id=v_old.id and business_id=v_old.business_id
  returning * into v_new;
  insert into public.nyilora_domain_audit
    (business_id,branch_id,actor_staff_id,action,entity_type,entity_id,old_value,new_value)
  values(v_old.business_id,v_old.branch_id,v_actor.id,'officer_registration_corrected',
    'loan_clients',v_old.id::text,to_jsonb(v_old),to_jsonb(v_new));
  return v_new;
end $$;

revoke all on function public.nyilora_correct_new_client(uuid,jsonb) from public,anon;
grant execute on function public.nyilora_correct_new_client(uuid,jsonb) to authenticated;
commit;

select to_regprocedure('public.nyilora_correct_new_client(uuid,jsonb)') is not null
  as officer_registration_correction_ready;
