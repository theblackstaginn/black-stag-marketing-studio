-- Direct made-to-order checkout and workshop fulfillment for approved Lace & Leather goods.
-- Lighter Armor remains available for owner-entered orders, but is intentionally not priced here.
alter table public.lace_leather_orders
  add column if not exists shipping_address jsonb,
  add column if not exists shipping_service text,
  add column if not exists shipping_amount numeric(10,2) not null default 0;

alter table public.artisan_orders
  add column if not exists customer_email text,
  add column if not exists shipping_address jsonb,
  add column if not exists shipping_service text,
  add column if not exists shipping_amount numeric(10,2) not null default 0,
  add column if not exists tracking_number text,
  add column if not exists tracking_url text;

update public.artisan_products p
set name=v.name, variant=v.variant, category=v.category, price=v.price, active=true, updated_at=now()
from public.brands b,
  (values
    ('CP-01','Leather Coin Purse','','Pouches & Reliquaries',50.00::numeric),
    ('BH-01','Leather Book Harness','','Book & Journal Goods',100.00::numeric),
    ('OW-01','Oakenson Acorn Leather Shoulder Bag','','Bags & Satchels',275.00::numeric),
    ('HOW-01','The Howlette','','Pouches & Reliquaries',65.00::numeric),
    ('MK-01','Leather Mushroom Keychain','Magpie Inkcap','Small Treasures',20.00::numeric),
    ('MK-02','Leather Mushroom Keychain','Amanita','Small Treasures',20.00::numeric),
    ('MK-03','Leather Mushroom Keychain','Deathcap','Small Treasures',20.00::numeric),
    ('MK-04','Leather Mushroom Keychain','Verdigris','Small Treasures',20.00::numeric),
    ('MK-05','Leather Mushroom Keychain','Bolete','Small Treasures',20.00::numeric),
    ('MK-06','Leather Mushroom Keychain','Webcap','Small Treasures',20.00::numeric)
  ) as v(sku,name,variant,category,price)
where p.brand_id=b.id and b.slug='lace-and-leather' and p.sku=v.sku;

insert into public.artisan_products(brand_id,sku,name,variant,category,price,active)
select b.id,v.sku,v.name,v.variant,v.category,v.price,true
from public.brands b cross join (values
  ('CP-01','Leather Coin Purse','','Pouches & Reliquaries',50.00::numeric),
  ('BH-01','Leather Book Harness','','Book & Journal Goods',100.00::numeric),
  ('OW-01','Oakenson Acorn Leather Shoulder Bag','','Bags & Satchels',275.00::numeric),
  ('HOW-01','The Howlette','','Pouches & Reliquaries',65.00::numeric),
  ('MK-01','Leather Mushroom Keychain','Magpie Inkcap','Small Treasures',20.00::numeric),
  ('MK-02','Leather Mushroom Keychain','Amanita','Small Treasures',20.00::numeric),
  ('MK-03','Leather Mushroom Keychain','Deathcap','Small Treasures',20.00::numeric),
  ('MK-04','Leather Mushroom Keychain','Verdigris','Small Treasures',20.00::numeric),
  ('MK-05','Leather Mushroom Keychain','Bolete','Small Treasures',20.00::numeric),
  ('MK-06','Leather Mushroom Keychain','Webcap','Small Treasures',20.00::numeric)
) v(sku,name,variant,category,price)
where b.slug='lace-and-leather'
on conflict (brand_id,sku) do update set
  name=excluded.name,variant=excluded.variant,category=excluded.category,price=excluded.price,active=true,updated_at=now();

create or replace function public.artisan_create_website_order(
  p_brand_id uuid,
  p_order_id text,
  p_customer_name text,
  p_customer_email text,
  p_shipping_address jsonb,
  p_shipping_service text,
  p_shipping_amount numeric,
  p_customer_note text,
  p_items jsonb
) returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_order uuid;
  v_item jsonb;
  v_product public.artisan_products%rowtype;
  v_qty integer;
  v_price numeric(12,2);
  v_email text;
  v_customer_note text;
begin
  if p_brand_id <> '956b245e-f60f-4e40-9d5b-0246d947ffb2'::uuid then
    raise exception 'Invalid brand' using errcode='22023';
  end if;
  if p_order_id is null or length(btrim(p_order_id)) not between 1 and 64 then
    raise exception 'Invalid website order reference' using errcode='22023';
  end if;
  if p_customer_name is null or length(btrim(p_customer_name)) not between 1 and 120 then
    raise exception 'Customer name is required' using errcode='22023';
  end if;
  v_email=lower(btrim(coalesce(p_customer_email,'')));
  v_customer_note=left(regexp_replace(coalesce(p_customer_note,''),'[[:cntrl:]]+',' ','g'),1000);
  if v_email !~ '^[^[:space:]@]+@[^[:space:]@]+[.][^[:space:]@]+$' then
    raise exception 'Valid customer email is required' using errcode='22023';
  end if;
  if p_shipping_service is null or p_shipping_service not in ('usps_ground_adv','usps_priority') or coalesce(p_shipping_amount,0)<0 then
    raise exception 'Invalid USPS shipping selection' using errcode='22023';
  end if;
  if p_shipping_address is null or jsonb_typeof(p_shipping_address)<>'object' or p_shipping_address->>'country'<>'US' then
    raise exception 'A domestic shipping address is required' using errcode='22023';
  end if;
  if jsonb_typeof(p_items)<>'array' or jsonb_array_length(p_items) not between 1 and 10 then
    raise exception 'Website order lines are invalid' using errcode='22023';
  end if;

  insert into public.artisan_orders(
    brand_id,customer_name,source,source_reference,payment_status,due_date,notes,
    customer_email,shipping_address,shipping_service,shipping_amount
  ) values (
    p_brand_id,btrim(p_customer_name),'website',p_order_id,'unpaid',null,
    'Website checkout order '||p_order_id||'. Production time begins after payment.'||
      case when v_customer_note<>'' then ' Customer details: '||v_customer_note else '' end,
    v_email,p_shipping_address,p_shipping_service,p_shipping_amount
  ) on conflict (brand_id,source,source_reference) do nothing returning id into v_order;
  if v_order is null then
    select o.id into v_order from public.artisan_orders o
    where o.brand_id=p_brand_id and o.source='website' and o.source_reference=p_order_id;
    return v_order;
  end if;

  for v_item in select value from jsonb_array_elements(p_items) loop
    select * into v_product
    from public.artisan_products p
    where p.brand_id=p_brand_id and p.sku=v_item->>'sku' and p.active;
    if not found or v_product.price is null then
      raise exception 'Website product is unavailable' using errcode='22023';
    end if;
    v_qty=(v_item->>'quantity')::integer;
    v_price=(v_item->>'unit_price')::numeric;
    if v_qty not between 1 and 99 or v_price is distinct from v_product.price then
      raise exception 'Website product price or quantity does not match the catalog' using errcode='22023';
    end if;
    insert into public.artisan_order_items(
      brand_id,order_id,product_id,sku_snapshot,name_snapshot,variant_snapshot,quantity,unit_price
    ) values (
      p_brand_id,v_order,v_product.id,v_product.sku,v_product.name,v_product.variant,v_qty,v_product.price
    );
  end loop;
  return v_order;
end;
$$;

revoke all on function public.artisan_create_website_order(uuid,text,text,text,jsonb,text,numeric,text,jsonb) from public,anon,authenticated;
grant execute on function public.artisan_create_website_order(uuid,text,text,text,jsonb,text,numeric,text,jsonb) to service_role;
