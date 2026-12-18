-- Add TikTok Shop as a source without changing existing order or fulfillment flows.
alter table public.artisan_orders drop constraint artisan_orders_source_check;
alter table public.artisan_orders add constraint artisan_orders_source_check
  check (source in ('manual','jess','etsy','website','market','tiktok'));

-- Track only message identifiers and triage outcomes; no email bodies or buyer PII.
create table public.artisan_tiktok_email_intake (
  mailbox text not null check (mailbox in ('lace','primary')),
  message_id text not null check (message_id ~ '^[a-fA-F0-9]{8,64}$'),
  order_reference text check (order_reference is null or order_reference ~ '^[0-9]{10,30}$'),
  outcome text not null check (outcome in ('imported','duplicate','review')),
  reason text check (reason is null or reason in ('unverified_sender','ambiguous_order','missing_order_id','missing_items','unknown_variant','uncertain_payment','other_incomplete')),
  order_id uuid references public.artisan_orders(id) on delete set null,
  processed_at timestamptz not null default now(),
  primary key(mailbox,message_id)
);
create index artisan_tiktok_email_intake_order_idx on public.artisan_tiktok_email_intake(order_id) where order_id is not null;
alter table public.artisan_tiktok_email_intake enable row level security;
revoke all on public.artisan_tiktok_email_intake from public,anon,authenticated;
grant select,insert,update on public.artisan_tiktok_email_intake to service_role;

-- Atomic, idempotent ingestion. Only a privileged server/automation can invoke it.
-- Missing or ambiguous data is triaged, never fabricated; no fulfillment writes.
create function public.artisan_import_tiktok_email(
  p_mailbox text, p_message_id text, p_order_reference text, p_due_date date,
  p_items jsonb, p_review_reason text default null
) returns jsonb language plpgsql security invoker set search_path = '' as $$
declare
  v_brand uuid;
  v_order uuid;
  v_item jsonb;
  v_product public.artisan_products%rowtype;
  v_seen text[] := array[]::text[];
  v_sku text;
  v_quantity integer;
  v_price numeric;
  v_result text;
  v_previous public.artisan_tiktok_email_intake%rowtype;
begin
  if p_mailbox is null or p_mailbox not in ('lace','primary')
    or p_message_id is null or p_message_id !~ '^[a-fA-F0-9]{8,64}$' then
    raise exception 'Invalid message identifier';
  end if;
  if p_order_reference is not null and p_order_reference !~ '^[0-9]{10,30}$' then
    raise exception 'Invalid TikTok order reference';
  end if;
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('artisan-tiktok:'||p_mailbox||':'||p_message_id,0));
  select * into v_previous from public.artisan_tiktok_email_intake
    where mailbox=p_mailbox and message_id=p_message_id;
  if found then
    return jsonb_build_object('outcome','already_processed','previous_outcome',v_previous.outcome,'order_id',v_previous.order_id);
  end if;

  select id into strict v_brand from public.brands where slug='lace-and-leather';
  if p_review_reason is not null then
    insert into public.artisan_tiktok_email_intake(mailbox,message_id,order_reference,outcome,reason)
      values(p_mailbox,p_message_id,p_order_reference,'review',p_review_reason);
    return jsonb_build_object('outcome','review','reason',p_review_reason);
  end if;
  if p_order_reference is null then raise exception 'Order reference required'; end if;
  if p_items is null or jsonb_typeof(p_items) <> 'array' then raise exception 'Items must be an array'; end if;
  if jsonb_array_length(p_items) not between 1 and 100 then raise exception 'Order lines required'; end if;
  -- Serialize duplicate order IDs across different notifications and mailboxes.
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('artisan-tiktok-order:'||p_order_reference,0));
  select id into v_order from public.artisan_orders
    where brand_id=v_brand and source='tiktok' and source_reference=p_order_reference;
  if found then
    v_result:='duplicate';
  else
    -- Validate every line before inserting any order.
    for v_item in select value from jsonb_array_elements(p_items) loop
      if jsonb_typeof(v_item) <> 'object' then raise exception 'Invalid order line'; end if;
      v_sku:=v_item->>'sku';
      if v_sku is null or v_sku !~ '^[A-Z0-9][A-Z0-9-]{1,39}$' or v_sku=any(v_seen) then raise exception 'Invalid or repeated SKU'; end if;
      v_seen:=array_append(v_seen,v_sku);
      if coalesce(v_item->>'quantity','') !~ '^[1-9][0-9]{0,3}$' then raise exception 'Invalid quantity'; end if;
      if v_item->>'unit_price' is not null and (v_item->>'unit_price') !~ '^[0-9]{1,10}(\.[0-9]{1,2})?$' then raise exception 'Invalid unit price'; end if;
      select * into v_product from public.artisan_products where brand_id=v_brand and sku=v_sku and active;
      if not found then raise exception 'Unknown or inactive SKU'; end if;
    end loop;
    insert into public.artisan_orders(brand_id,customer_name,source,source_reference,payment_status,due_date,notes)
      values(v_brand,'TikTok Shop order','tiktok',p_order_reference,'paid',p_due_date,
        'Imported from paid-order email. Confirm dispatch deadline and shipping in TikTok Seller Center.')
      on conflict (brand_id,source,source_reference) do nothing returning id into v_order;
    if v_order is null then
      select id into strict v_order from public.artisan_orders
        where brand_id=v_brand and source='tiktok' and source_reference=p_order_reference;
      v_result:='duplicate';
    else
      for v_item in select value from jsonb_array_elements(p_items) loop
        select * into strict v_product from public.artisan_products where brand_id=v_brand and sku=v_item->>'sku' and active;
        v_quantity:=(v_item->>'quantity')::integer;
        v_price:=(v_item->>'unit_price')::numeric;
        insert into public.artisan_order_items(brand_id,order_id,product_id,sku_snapshot,name_snapshot,variant_snapshot,quantity,unit_price)
          values(v_brand,v_order,v_product.id,v_product.sku,v_product.name,v_product.variant,v_quantity,v_price);
      end loop;
      v_result:='imported';
    end if;
  end if;
  insert into public.artisan_tiktok_email_intake(mailbox,message_id,order_reference,outcome,order_id)
    values(p_mailbox,p_message_id,p_order_reference,v_result,v_order);
  return jsonb_build_object('outcome',v_result,'order_id',v_order);
end;
$$;
revoke all on function public.artisan_import_tiktok_email(text,text,text,date,jsonb,text) from public,anon,authenticated;
grant execute on function public.artisan_import_tiktok_email(text,text,text,date,jsonb,text) to service_role;