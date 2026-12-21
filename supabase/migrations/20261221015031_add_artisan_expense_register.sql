-- Private expense register for The Artisan's Tax Ledger.
-- Existing production orders, products, and payment tables remain unchanged.
create table public.artisan_expenses (
  id uuid primary key default gen_random_uuid(),
  brand_id uuid not null references public.brands(id) on delete restrict,
  expense_date date not null check (expense_date >= date '1900-01-01'),
  category text not null check (category in ('materials','supplies','equipment','shipping','fees','advertising','professional','software','market','travel','utilities','other')),
  vendor text not null check (length(btrim(vendor)) between 1 and 180),
  description text not null check (length(btrim(description)) between 1 and 500),
  amount numeric(12,2) not null check (amount > 0),
  currency text not null default 'USD' check (currency = 'USD'),
  receipt_reference text not null default '' check (length(receipt_reference) <= 400),
  notes text not null default '' check (length(notes) <= 2000),
  active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
comment on table public.artisan_expenses is 'Private, owner-managed expense payments and receipt references for accountant review; categories do not determine tax deductibility.';
create index artisan_expenses_brand_date_idx on public.artisan_expenses (brand_id,expense_date,id);
alter table public.artisan_expenses enable row level security;
revoke all on public.artisan_expenses from public,anon,authenticated;
grant select, insert, update on public.artisan_expenses to authenticated;
grant select, insert, update on public.artisan_expenses to service_role;
create policy "Artisan expense owner read" on public.artisan_expenses for select to authenticated using (public.owns_brand(brand_id));
create policy "Artisan expense owner insert" on public.artisan_expenses for insert to authenticated with check (public.owns_brand(brand_id));
create policy "Artisan expense owner update" on public.artisan_expenses for update to authenticated using (public.owns_brand(brand_id)) with check (public.owns_brand(brand_id));
