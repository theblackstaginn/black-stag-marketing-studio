-- Owner-readable, server-written Etsy payment ledger. No buyer data or credentials.
create table public.artisan_etsy_ledger_entries (
  brand_id uuid not null references public.brands(id) on delete restrict,
  entry_id text not null check (entry_id ~ '^[0-9]{1,20}$'),
  posted_at timestamptz not null,
  ledger_type text not null check (length(ledger_type) between 1 and 100),
  amount_minor bigint not null check (amount_minor between -999999999999 and 999999999999),
  currency text not null check (currency ~ '^[A-Z]{3}$'),
  reference_type text not null default '' check (length(reference_type) <= 100),
  imported_at timestamptz not null default now(),
  primary key (brand_id,entry_id)
);
create index artisan_etsy_ledger_brand_date_idx on public.artisan_etsy_ledger_entries (brand_id,posted_at,entry_id);
create table public.artisan_etsy_ledger_sync (
  brand_id uuid not null references public.brands(id) on delete restrict,
  month_start date not null check (extract(day from month_start)=1),
  covered_through timestamptz not null,
  entry_count integer not null check (entry_count >= 0),
  synced_at timestamptz not null default now(),
  primary key (brand_id,month_start)
);
comment on table public.artisan_etsy_ledger_entries is 'Private Etsy payment-account events; signed original minor units, no buyer data, payouts must not be counted as revenue.';
comment on table public.artisan_etsy_ledger_sync is 'Months with successfully imported complete Etsy API ledger pages through the reported timestamp.';
alter table public.artisan_etsy_ledger_entries enable row level security;
alter table public.artisan_etsy_ledger_sync enable row level security;
revoke all on public.artisan_etsy_ledger_entries,public.artisan_etsy_ledger_sync from public,anon,authenticated;
grant select on public.artisan_etsy_ledger_entries,public.artisan_etsy_ledger_sync to authenticated;
grant select,insert,update on public.artisan_etsy_ledger_entries,public.artisan_etsy_ledger_sync to service_role;
create policy "Owner reads Etsy ledger entries" on public.artisan_etsy_ledger_entries for select to authenticated using(public.owns_brand(brand_id));
create policy "Owner reads Etsy ledger sync coverage" on public.artisan_etsy_ledger_sync for select to authenticated using(public.owns_brand(brand_id));
