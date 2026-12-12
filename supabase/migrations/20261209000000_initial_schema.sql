create extension if not exists pgcrypto;

create sequence if not exists public.order_number_seq;

create table public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  email text not null,
  full_name text not null check (length(trim(full_name)) between 1 and 120),
  phone text unique,
  role text not null default 'salesperson' check (role in ('admin', 'salesperson')),
  route text not null default 'CIDCO' check (route in ('CIDCO', 'Satpur', 'Gangapur Road', 'College Road', 'Panchavati', 'Nashik Road')),
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table public.user_invitations (
  id uuid primary key default gen_random_uuid(),
  email text not null check (email = lower(trim(email))),
  full_name text not null check (length(trim(full_name)) between 1 and 120),
  phone text not null unique check (phone ~ '^[0-9]{10}$'),
  route text not null check (route in ('CIDCO', 'Satpur', 'Gangapur Road', 'College Road', 'Panchavati', 'Nashik Road')),
  invited_by uuid references public.profiles(id),
  accepted_user_id uuid unique references auth.users(id),
  created_at timestamptz not null default now(),
  accepted_at timestamptz
);
create unique index user_invitations_pending_email_ci
  on public.user_invitations (lower(email)) where accepted_user_id is null;

create or replace function public.is_active_user()
returns boolean
language sql stable security definer
set search_path = ''
as $$
  select exists (
    select 1 from public.profiles p
    where p.id = auth.uid() and p.is_active
  );
$$;

create or replace function public.is_admin()
returns boolean
language sql stable security definer
set search_path = ''
as $$
  select exists (
    select 1 from public.profiles p
    where p.id = auth.uid() and p.is_active and p.role = 'admin'
  );
$$;

create or replace function public.create_profile_for_auth_user()
returns trigger
language plpgsql security definer
set search_path = ''
as $$
declare
  v_invitation public.user_invitations%rowtype;
begin
  if new.invited_at is null then
    raise exception 'Bhavya accounts must be created with an administrator invitation.';
  end if;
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

create trigger auth_user_profile_created
after insert on auth.users
for each row execute function public.create_profile_for_auth_user();

create table public.products (
  id uuid primary key default gen_random_uuid(),
  sku text not null check (length(trim(sku)) between 1 and 64),
  name text not null check (length(trim(name)) between 1 and 160),
  category text not null check (length(trim(category)) between 1 and 100),
  unit text not null check (length(trim(unit)) between 1 and 80),
  price numeric(12,2) not null check (price >= 0),
  tax_rate numeric(5,2) not null default 0 check (tax_rate between 0 and 100),
  description text not null default '' check (length(description) <= 500),
  image_url text check (image_url is null or image_url ~ '^https://'),
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create unique index products_sku_unique_ci on public.products (lower(sku));

create table public.customers (
  id uuid primary key default gen_random_uuid(),
  name text not null check (length(trim(name)) between 1 and 160),
  phone text not null unique check (phone ~ '^[0-9]{10}$'),
  address text not null default '' check (length(address) <= 300),
  created_by uuid not null references public.profiles(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index customers_name_ci on public.customers (lower(name));

create table public.orders (
  id uuid primary key default gen_random_uuid(),
  order_number text not null unique,
  invoice_number text not null unique,
  created_by uuid not null references public.profiles(id),
  customer_id uuid references public.customers(id),
  customer_name text not null,
  customer_phone text not null check (customer_phone ~ '^[0-9]{10}$'),
  delivery_address text not null default '',
  route text not null check (route in ('CIDCO', 'Satpur', 'Gangapur Road', 'College Road', 'Panchavati', 'Nashik Road')),
  notes text not null default '',
  payment_method text not null,
  payment_status text not null default 'unpaid' check (payment_status in ('unpaid', 'paid', 'partial')),
  status text not null default 'submitted' check (status in ('draft', 'submitted', 'confirmed', 'packed', 'dispatched', 'delivered', 'cancelled')),
  subtotal numeric(12,2) not null check (subtotal >= 0),
  discount_amount numeric(12,2) not null default 0 check (discount_amount >= 0),
  tax_total numeric(12,2) not null default 0 check (tax_total >= 0),
  grand_total numeric(12,2) not null check (grand_total >= 0),
  request_id uuid not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (created_by, request_id)
);
create index orders_created_by_created_at on public.orders (created_by, created_at desc);
create index orders_route_created_at on public.orders (route, created_at desc);
create index orders_status_created_at on public.orders (status, created_at desc);

create table public.order_items (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null references public.orders(id) on delete restrict,
  product_id uuid not null references public.products(id) on delete restrict,
  sku text not null,
  product_name text not null,
  category text not null,
  unit text not null,
  quantity integer not null check (quantity between 1 and 100000),
  unit_price numeric(12,2) not null check (unit_price >= 0),
  tax_rate numeric(5,2) not null check (tax_rate between 0 and 100),
  line_subtotal numeric(12,2) not null check (line_subtotal >= 0),
  tax_amount numeric(12,2) not null check (tax_amount >= 0),
  unique (order_id, product_id)
);

create table public.order_events (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null references public.orders(id) on delete restrict,
  actor_id uuid not null references public.profiles(id),
  event_type text not null,
  from_value text,
  to_value text,
  details jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);

create table public.login_activity (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id),
  event_type text not null check (event_type in ('login', 'logout')),
  created_at timestamptz not null default now()
);

create table public.audit_logs (
  id uuid primary key default gen_random_uuid(),
  actor_id uuid references public.profiles(id),
  action text not null,
  entity_type text not null,
  entity_id text,
  details jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);

create or replace function public.touch_updated_at()
returns trigger language plpgsql
set search_path = public
as $$
begin
  new.updated_at := now();
  return new;
end;
$$;
create trigger profiles_touch_updated_at before update on public.profiles
for each row execute function public.touch_updated_at();
create trigger products_touch_updated_at before update on public.products
for each row execute function public.touch_updated_at();
create trigger customers_touch_updated_at before update on public.customers
for each row execute function public.touch_updated_at();
create trigger orders_touch_updated_at before update on public.orders
for each row execute function public.touch_updated_at();

create or replace function public.audit_product_change()
returns trigger language plpgsql security definer
set search_path = ''
as $$
begin
  if tg_op = 'DELETE' then
    insert into public.audit_logs (actor_id, action, entity_type, entity_id, details)
    values (auth.uid(), 'delete', 'product', old.id::text,
      jsonb_build_object('sku', old.sku, 'active', old.is_active));
    return old;
  end if;
  insert into public.audit_logs (actor_id, action, entity_type, entity_id, details)
  values (
    auth.uid(),
    lower(tg_op),
    'product',
    new.id::text,
    jsonb_build_object('sku', new.sku, 'active', new.is_active)
  );
  return new;
end;
$$;
create trigger products_audit after insert or update or delete on public.products
for each row execute function public.audit_product_change();

create or replace function public.create_order(p_order jsonb)
returns uuid
language plpgsql security definer
set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_request uuid := (p_order ->> 'request_id')::uuid;
  v_order_id uuid;
  v_customer_id uuid;
  v_seq bigint;
  v_subtotal numeric(12,2) := 0;
  v_discount numeric(12,2) := 0;
  v_tax numeric(12,2) := 0;
  v_total numeric(12,2) := 0;
  v_discount_input numeric(12,2);
  v_item jsonb;
  v_product public.products%rowtype;
  v_qty integer;
  v_line numeric(12,2);
  v_tax_line numeric(12,2);
  v_name text;
  v_phone text;
  v_route text;
begin
  if v_actor is null or not public.is_active_user() then
    raise exception 'An active signed-in account is required.';
  end if;
  if v_request is null then raise exception 'Order request identifier is required.'; end if;

  select id into v_order_id from public.orders
  where created_by = v_actor and request_id = v_request;
  if v_order_id is not null then return v_order_id; end if;

  v_name := trim(coalesce(p_order ->> 'customer_name', ''));
  v_phone := regexp_replace(coalesce(p_order ->> 'customer_phone', ''), '[^0-9]', '', 'g');
  v_route := p_order ->> 'route';
  if length(v_name) not between 1 and 160 then raise exception 'Customer name is required.'; end if;
  if v_phone !~ '^[0-9]{10}$' then raise exception 'A valid 10-digit customer phone is required.'; end if;
  if v_route is null or v_route not in ('CIDCO', 'Satpur', 'Gangapur Road', 'College Road', 'Panchavati', 'Nashik Road') then
    raise exception 'Select a valid Nashik route.';
  end if;
  if not public.is_admin() and not exists (
    select 1 from public.profiles where id = v_actor and route = v_route and is_active
  ) then
    raise exception 'Select your assigned delivery route.';
  end if;
  if coalesce(jsonb_typeof(p_order -> 'items'), '') <> 'array' then
    raise exception 'Order items must be provided as a list.';
  end if;
  if jsonb_array_length(p_order -> 'items') not between 1 and 100 then
    raise exception 'An order must contain between 1 and 100 items.';
  end if;
  if (select count(*) from jsonb_array_elements(p_order -> 'items'))
      <> (select count(distinct value ->> 'product_id') from jsonb_array_elements(p_order -> 'items')) then
    raise exception 'An order cannot contain the same product more than once.';
  end if;
  if coalesce(p_order ->> 'payment_method', '') not in
      ('Cash on Delivery', 'UPI / QR on Delivery', 'Credit / Udhaar') then
    raise exception 'Select a valid payment method or terms.';
  end if;
  if length(coalesce(p_order ->> 'delivery_address', '')) > 300 then
    raise exception 'Delivery address is too long.';
  end if;
  if length(coalesce(p_order ->> 'notes', '')) > 1000 then
    raise exception 'Order notes are too long.';
  end if;

  insert into public.customers (name, phone, address, created_by)
  values (v_name, v_phone, trim(coalesce(p_order ->> 'delivery_address', '')), v_actor)
  on conflict (phone) do update set
    name = excluded.name,
    address = excluded.address,
    updated_at = now()
  returning id into v_customer_id;

  for v_item in select value from jsonb_array_elements(p_order -> 'items')
  loop
    v_qty := (v_item ->> 'quantity')::integer;
    if v_qty not between 1 and 100000 then raise exception 'Item quantities must be positive whole numbers.'; end if;
    select * into v_product from public.products
    where id = (v_item ->> 'product_id')::uuid and is_active;
    if not found then raise exception 'A selected product is no longer available.'; end if;
    v_line := round(v_product.price * v_qty, 2);
    v_subtotal := v_subtotal + v_line;
  end loop;

  v_discount_input := greatest(0, coalesce((p_order ->> 'discount_amount')::numeric, 0));
  if coalesce((p_order ->> 'discount_amount')::numeric, 0) < 0 then
    raise exception 'Discount cannot be negative.';
  end if;
  if v_discount_input > v_subtotal then raise exception 'Discount cannot exceed the order subtotal.'; end if;
  v_discount := round(v_discount_input, 2);

  v_seq := nextval('public.order_number_seq');
  insert into public.orders (
    order_number, invoice_number, created_by, customer_id, customer_name, customer_phone,
    delivery_address, route, notes, payment_method, status, subtotal, discount_amount,
    tax_total, grand_total, request_id
  ) values (
    'BE-' || to_char(now() at time zone 'Asia/Kolkata', 'YYYYMMDD') || '-' || lpad(v_seq::text, 6, '0'),
    'BEI-' || to_char(now() at time zone 'Asia/Kolkata', 'YYYYMMDD') || '-' || lpad(v_seq::text, 6, '0'),
    v_actor, v_customer_id, v_name, v_phone, trim(coalesce(p_order ->> 'delivery_address', '')),
    v_route, left(trim(coalesce(p_order ->> 'notes', '')), 1000),
    left(trim(coalesce(p_order ->> 'payment_method', 'Cash on Delivery')), 80),
    'submitted', v_subtotal, v_discount, 0, 0, v_request
  ) returning id into v_order_id;

  for v_item in select value from jsonb_array_elements(p_order -> 'items')
  loop
    v_qty := (v_item ->> 'quantity')::integer;
    select * into v_product from public.products
    where id = (v_item ->> 'product_id')::uuid and is_active;
    v_line := round(v_product.price * v_qty, 2);
    v_tax_line := 0;
    v_tax := 0;
    insert into public.order_items (
      order_id, product_id, sku, product_name, category, unit, quantity,
      unit_price, tax_rate, line_subtotal, tax_amount
    ) values (
      v_order_id, v_product.id, v_product.sku, v_product.name, v_product.category,
      v_product.unit, v_qty, v_product.price, 0, v_line, 0
    );
  end loop;

  v_total := greatest(0, round(v_subtotal - v_discount, 2));
  update public.orders set tax_total = 0, grand_total = v_total where id = v_order_id;
  insert into public.order_events (order_id, actor_id, event_type, to_value)
  values (v_order_id, v_actor, 'order_created', 'submitted');
  insert into public.audit_logs (actor_id, action, entity_type, entity_id)
  values (v_actor, 'create', 'order', v_order_id::text);
  return v_order_id;
end;
$$;

create or replace function public.update_order_status(p_order_id uuid, p_status text, p_confirm boolean default false)
returns void language plpgsql security definer
set search_path = ''
as $$
declare v_old text;
  v_old_position integer;
  v_new_position integer;
begin
  if not public.is_admin() then raise exception 'Only an active admin can change order status.'; end if;
  if p_status is null or p_status not in ('confirmed', 'packed', 'dispatched', 'delivered', 'cancelled') then
    raise exception 'Invalid order status.';
  end if;
  select status into v_old from public.orders where id = p_order_id for update;
  if not found then raise exception 'Order not found.'; end if;
  if v_old = 'cancelled' or v_old = 'delivered' then raise exception 'This order cannot transition from its current status.'; end if;
  if p_status = 'cancelled' then
    if p_confirm is distinct from true then raise exception 'Cancellation requires explicit confirmation.'; end if;
  else
    v_old_position := array_position(array['submitted','confirmed','packed','dispatched','delivered']::text[], v_old);
    v_new_position := array_position(array['submitted','confirmed','packed','dispatched','delivered']::text[], p_status);
    if v_old_position is null or v_new_position <> v_old_position + 1 then
      raise exception 'Order status must move forward one step at a time.';
    end if;
  end if;
  update public.orders set status = p_status, updated_at = now() where id = p_order_id;
  insert into public.order_events (order_id, actor_id, event_type, from_value, to_value)
  values (p_order_id, auth.uid(), 'status_changed', v_old, p_status);
  insert into public.audit_logs (actor_id, action, entity_type, entity_id, details)
  values (auth.uid(), 'status_changed', 'order', p_order_id::text, jsonb_build_object('from', v_old, 'to', p_status));
end;
$$;

create or replace function public.update_payment_status(p_order_id uuid, p_status text)
returns void language plpgsql security definer
set search_path = ''
as $$
declare v_old text;
begin
  if not public.is_admin() then raise exception 'Only an active admin can update payment status.'; end if;
  if p_status is null or p_status not in ('unpaid', 'paid', 'partial') then raise exception 'Invalid payment status.'; end if;
  select payment_status into v_old from public.orders where id = p_order_id for update;
  if not found then raise exception 'Order not found.'; end if;
  if v_old = p_status then return; end if;
  update public.orders set payment_status = p_status, updated_at = now() where id = p_order_id;
  insert into public.order_events (order_id, actor_id, event_type, from_value, to_value)
  values (p_order_id, auth.uid(), 'payment_status_changed', v_old, p_status);
  insert into public.audit_logs (actor_id, action, entity_type, entity_id, details)
  values (auth.uid(), 'payment_status_changed', 'order', p_order_id::text,
    jsonb_build_object('from', v_old, 'to', p_status));
end;
$$;

create or replace function public.set_salesperson_active(p_user_id uuid, p_active boolean)
returns void language plpgsql security definer
set search_path = ''
as $$
begin
  if not public.is_admin() then raise exception 'Only an active admin can manage accounts.'; end if;
  if p_active is null then raise exception 'Account state is required.'; end if;
  update public.profiles set is_active = p_active, updated_at = now()
  where id = p_user_id and role = 'salesperson';
  if not found then raise exception 'Salesperson account not found.'; end if;
  insert into public.audit_logs (actor_id, action, entity_type, entity_id, details)
  values (auth.uid(), case when p_active then 'reactivate' else 'deactivate' end, 'profile', p_user_id::text,
    jsonb_build_object('is_active', p_active));
end;
$$;

create or replace function public.record_login_activity(p_event text)
returns void language plpgsql security definer
set search_path = ''
as $$
begin
  if not public.is_active_user() then raise exception 'Account is disabled.'; end if;
  if p_event is null or p_event not in ('login', 'logout') then raise exception 'Invalid activity event.'; end if;
  insert into public.login_activity (user_id, event_type) values (auth.uid(), p_event);
end;
$$;

alter table public.profiles enable row level security;
alter table public.user_invitations enable row level security;
alter table public.products enable row level security;
alter table public.customers enable row level security;
alter table public.orders enable row level security;
alter table public.order_items enable row level security;
alter table public.order_events enable row level security;
alter table public.login_activity enable row level security;
alter table public.audit_logs enable row level security;

create policy "profiles own or admin read" on public.profiles for select to authenticated
using (id = auth.uid() or public.is_admin());
create policy "active users read active products" on public.products for select to authenticated
using ((is_active and public.is_active_user()) or public.is_admin());
create policy "admins manage products" on public.products for all to authenticated
using (public.is_admin()) with check (public.is_admin());
create policy "active users read shared customers" on public.customers for select to authenticated
using (public.is_active_user());
create policy "orders own or admin read" on public.orders for select to authenticated
using ((created_by = auth.uid() and public.is_active_user()) or public.is_admin());
create policy "order items via visible order" on public.order_items for select to authenticated
using (exists (select 1 from public.orders o where o.id = order_id));
create policy "order events via visible order" on public.order_events for select to authenticated
using (exists (select 1 from public.orders o where o.id = order_id));
create policy "admins read login activity" on public.login_activity for select to authenticated
using (public.is_admin());
create policy "admins read audit logs" on public.audit_logs for select to authenticated
using (public.is_admin());

revoke all on public.profiles, public.products, public.customers, public.orders, public.order_items,
  public.order_events, public.login_activity, public.audit_logs, public.user_invitations
  from public, anon, authenticated;
revoke all on sequence public.order_number_seq from public, anon, authenticated;
revoke execute on function public.create_order(jsonb),
  public.update_order_status(uuid, text, boolean),
  public.update_payment_status(uuid, text),
  public.set_salesperson_active(uuid, boolean),
  public.record_login_activity(text) from public, anon, authenticated;
grant select on public.profiles, public.products, public.customers, public.orders, public.order_items,
  public.order_events to authenticated;
grant select on public.login_activity, public.audit_logs to authenticated;
grant insert, update on public.products to authenticated;
grant execute on function public.create_order(jsonb),
  public.update_order_status(uuid, text, boolean),
  public.update_payment_status(uuid, text),
  public.set_salesperson_active(uuid, boolean),
  public.record_login_activity(text) to authenticated;
