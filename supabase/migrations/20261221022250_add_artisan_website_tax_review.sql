create table public.artisan_website_tax_review (
  brand_id uuid not null references public.brands(id),
  website_order_id uuid not null references public.lace_leather_orders(id),
  treatment text not null check (treatment in ('checkout_test','include')),
  reviewed_at timestamptz not null default now(),
  primary key (brand_id, website_order_id)
);
alter table public.artisan_website_tax_review enable row level security;
revoke all on public.artisan_website_tax_review from public, anon, authenticated;
grant select, insert, update on public.artisan_website_tax_review to authenticated;
create policy website_tax_review_select on public.artisan_website_tax_review for select to authenticated using (public.owns_brand(brand_id) and exists(select 1 from public.lace_leather_orders o where o.id=website_order_id and o.brand_id=artisan_website_tax_review.brand_id and o.source='website'));
create policy website_tax_review_insert on public.artisan_website_tax_review for insert to authenticated with check (public.owns_brand(brand_id) and exists(select 1 from public.lace_leather_orders o where o.id=website_order_id and o.brand_id=artisan_website_tax_review.brand_id and o.source='website'));
create policy website_tax_review_update on public.artisan_website_tax_review for update to authenticated using (public.owns_brand(brand_id) and exists(select 1 from public.lace_leather_orders o where o.id=website_order_id and o.brand_id=artisan_website_tax_review.brand_id and o.source='website')) with check (public.owns_brand(brand_id) and exists(select 1 from public.lace_leather_orders o where o.id=website_order_id and o.brand_id=artisan_website_tax_review.brand_id and o.source='website'));
create index artisan_website_tax_review_order_idx on public.artisan_website_tax_review(website_order_id);