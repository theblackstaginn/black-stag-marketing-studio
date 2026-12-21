create table public.artisan_builds (
 id uuid primary key default gen_random_uuid(),
 brand_id uuid not null references public.brands(id) on delete cascade,
 product_id uuid references public.artisan_products(id) on delete set null,
 order_item_id uuid references public.artisan_order_items(id) on delete set null,
 title text not null check (length(btrim(title)) between 1 and 180),
 quantity integer not null default 1 check (quantity between 1 and 10000),
 elapsed_seconds bigint not null default 0 check (elapsed_seconds >= 0),
 started_at timestamptz,
 completed_at timestamptz,
 material_cost numeric(12,2) check (material_cost >= 0),
 sale_value numeric(12,2) check (sale_value >= 0),
 hourly_rate numeric(12,2) check (hourly_rate >= 0),
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(),
 check (completed_at is null or started_at is null)
);
create index artisan_builds_brand_created_idx on public.artisan_builds(brand_id, created_at desc);
create index artisan_builds_product_idx on public.artisan_builds(product_id);
create index artisan_builds_order_item_idx on public.artisan_builds(order_item_id);
create unique index artisan_builds_one_running_idx on public.artisan_builds(brand_id) where started_at is not null;
alter table public.artisan_builds enable row level security;
revoke all on public.artisan_builds from public, anon, authenticated;
grant select, insert, update on public.artisan_builds to authenticated;
create policy "Artisan build owner read" on public.artisan_builds for select to authenticated using (public.owns_brand(brand_id));
create policy "Artisan build owner insert" on public.artisan_builds for insert to authenticated with check (
 public.owns_brand(brand_id)
 and (product_id is null or exists(select 1 from public.artisan_products p where p.id=product_id and p.brand_id=artisan_builds.brand_id))
 and (order_item_id is null or exists(select 1 from public.artisan_order_items i where i.id=order_item_id and i.brand_id=artisan_builds.brand_id))
);
create policy "Artisan build owner update" on public.artisan_builds for update to authenticated using (public.owns_brand(brand_id)) with check (
 public.owns_brand(brand_id)
 and (product_id is null or exists(select 1 from public.artisan_products p where p.id=product_id and p.brand_id=artisan_builds.brand_id))
 and (order_item_id is null or exists(select 1 from public.artisan_order_items i where i.id=order_item_id and i.brand_id=artisan_builds.brand_id))
);
create function public.artisan_build_transition(p_id uuid,p_action text)
returns public.artisan_builds
language plpgsql security invoker set search_path = ''
as $$
declare b public.artisan_builds; t timestamptz; 
begin
 select * into b from public.artisan_builds where id=p_id for update;
 if not found then raise exception 'Build not found or not accessible'; end if;
 t := clock_timestamp();
 if p_action='start' then
   if b.completed_at is not null then raise exception 'This build is complete'; end if;
   if b.started_at is null then
     update public.artisan_builds set started_at=t,updated_at=t where id=p_id returning * into b;
   end if;
 elsif p_action in ('pause','complete') then
   if b.completed_at is not null then return b; end if;
   update public.artisan_builds set
      elapsed_seconds=elapsed_seconds+case when started_at is null then 0 else greatest(0,floor(extract(epoch from t-started_at)))::bigint end,
      started_at=null,completed_at=case when p_action='complete' then t else null end,updated_at=t
   where id=p_id returning * into b;
 else raise exception 'Unknown timer action';
 end if;
 return b;
exception when unique_violation then raise exception 'Pause your running build before starting another';
end;
$$;
revoke all on function public.artisan_build_transition(uuid,text) from public, anon;
grant execute on function public.artisan_build_transition(uuid,text) to authenticated;
