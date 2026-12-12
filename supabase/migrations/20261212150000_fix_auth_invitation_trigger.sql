create or replace function public.create_profile_for_auth_user()
returns trigger
language plpgsql security definer
set search_path = ''
as $$
declare
  v_invitation public.user_invitations%rowtype;
begin
  select * into v_invitation
  from public.user_invitations
  where lower(email) = lower(coalesce(new.email, ''))
    and accepted_user_id is null
  for update;
  if not found then
    raise exception 'Bhavya accounts must be created with an administrator invitation.';
  end if;
  insert into public.profiles (id, email, full_name, phone, route)
  values (new.id, lower(new.email), v_invitation.full_name, v_invitation.phone, v_invitation.route);
  update public.user_invitations
  set accepted_user_id = new.id, accepted_at = now()
  where id = v_invitation.id;
  return new;
end;
$$;
