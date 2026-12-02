-- Artisan's Ledger: private handmade product catalog and physical order queue.
-- Existing website/digital orders, inventory and payment routines are not changed.
create table public.artisan_products (
  id uuid primary key default gen_random_uuid(),
  brand_id uuid not null references public.brands(id) on delete cascade,
  sku text not null check (sku ~ '^[A-Z0-9][A-Z0-9-]{1,39}$'),
  name text not null check (length(btrim(name)) between 1 and 180),
  variant text not null default '',
  category text not null default 'Small Treasures',
  price numeric(12,2) check (price >= 0),
  photo_url text not null default '',
  active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (brand_id, sku),
  unique (brand_id, id)
);
create table public.artisan_orders (
  id uuid primary key default gen_random_uuid(),
  brand_id uuid not null references public.brands(id) on delete cascade,
  order_number text not null unique default ('LL-' || upper(substr(replace(gen_random_uuid()::text,'-',''),1,12))),
  customer_name text not null check (length(btrim(customer_name)) between 1 and 180),
  source text not null default 'manual' check (source in ('manual','jess','etsy','website','market')),
  source_reference text check (source_reference is null or length(btrim(source_reference)) between 1 and 200),
  payment_status text not null default 'unpaid' check (payment_status in ('unpaid','partial','paid','refunded')),
  due_date date,
  notes text not null default '',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (brand_id, id),
  unique (brand_id, source, source_reference)
);
create table public.artisan_order_items (
  id uuid primary key default gen_random_uuid(),
  brand_id uuid not null,
  order_id uuid not null,
  product_id uuid not null,
  sku_snapshot text not null,
  name_snapshot text not null,
  variant_snapshot text not null default '',
  quantity integer not null check (quantity between 1 and 10000),
  unit_price numeric(12,2) check (unit_price >= 0),
  stage text not null default 'ordered' check (stage in ('ordered','in_progress','cut','stitched','ready','fulfilled','cancelled')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  foreign key (brand_id,order_id) references public.artisan_orders(brand_id,id) on delete cascade,
  foreign key (brand_id,product_id) references public.artisan_products(brand_id,id) on delete restrict
);
create index artisan_orders_brand_due_idx on public.artisan_orders(brand_id,due_date);
create index artisan_items_order_idx on public.artisan_order_items(brand_id,order_id);
create index artisan_items_product_idx on public.artisan_order_items(brand_id,product_id);
create index artisan_items_stage_idx on public.artisan_order_items(brand_id,stage);
alter table public.artisan_products enable row level security;
alter table public.artisan_orders enable row level security;
alter table public.artisan_order_items enable row level security;
revoke all on public.artisan_products,public.artisan_orders,public.artisan_order_items from public,anon,authenticated;
grant select,insert,update on public.artisan_products,public.artisan_orders,public.artisan_order_items to authenticated;
grant select,insert,update,delete on public.artisan_products,public.artisan_orders,public.artisan_order_items to service_role;
create policy "Artisan product owner access" on public.artisan_products for all to authenticated using (public.owns_brand(brand_id)) with check (public.owns_brand(brand_id));
create policy "Artisan order owner access" on public.artisan_orders for all to authenticated using (public.owns_brand(brand_id)) with check (public.owns_brand(brand_id));
create policy "Artisan order item owner access" on public.artisan_order_items for all to authenticated using (public.owns_brand(brand_id)) with check (public.owns_brand(brand_id));
-- Atomic creation: either the order and every line are saved, or none are.
create function public.artisan_create_order(p_brand_id uuid,p_customer_name text,p_source text,p_source_reference text,p_payment_status text,p_due_date date,p_notes text,p_items jsonb)
returns uuid language plpgsql security invoker set search_path = '' as $$
declare v_order uuid; v_item jsonb; v_product public.artisan_products%rowtype;
begin
  if (select auth.uid()) is null or not public.owns_brand(p_brand_id) then raise exception 'Not authorized' using errcode='42501'; end if;
  if p_items is null or jsonb_typeof(p_items) <> 'array' then raise exception 'Items must be an array'; end if;
  if jsonb_array_length(p_items) not between 1 and 100 then raise exception 'Add 1 to 100 order lines'; end if;
  insert into public.artisan_orders(brand_id,customer_name,source,source_reference,payment_status,due_date,notes)
  values(p_brand_id,btrim(p_customer_name),p_source,nullif(btrim(p_source_reference),''),p_payment_status,p_due_date,coalesce(p_notes,'')) returning id into v_order;
  for v_item in select value from jsonb_array_elements(p_items) loop
    select * into v_product from public.artisan_products where brand_id=p_brand_id and id=(v_item->>'product_id')::uuid and active;
    if not found then raise exception 'Product is unavailable'; end if;
    insert into public.artisan_order_items(brand_id,order_id,product_id,sku_snapshot,name_snapshot,variant_snapshot,quantity,unit_price)
    values(p_brand_id,v_order,v_product.id,v_product.sku,v_product.name,v_product.variant,(v_item->>'quantity')::integer,
      coalesce((v_item->>'unit_price')::numeric,v_product.price));
  end loop;
  return v_order;
end;
$$;
revoke all on function public.artisan_create_order(uuid,text,text,text,text,date,text,jsonb) from public,anon,authenticated;
grant execute on function public.artisan_create_order(uuid,text,text,text,text,date,text,jsonb) to authenticated;
-- Only established products and confirmed mushroom names; prices remain unspecified.
insert into public.artisan_products(brand_id,sku,name,variant,category)
select b.id,v.sku,v.name,v.variant,v.category from public.brands b cross join (values
 ('MK-01','Leather Mushroom Keychain','Magpie','Small Treasures'),
 ('MK-02','Leather Mushroom Keychain','Amanita','Small Treasures'),
 ('CP-01','Leather Coin Purse','','Pouches & Reliquaries'),
 ('LA-01','Leather Lighter Armor','','Small Treasures'),
 ('BH-01','Leather Book Harness','','Book & Journal Goods')
) v(sku,name,variant,category) where b.slug='lace-and-leather' on conflict (brand_id,sku) do nothing;
;
