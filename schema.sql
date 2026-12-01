-- ============================================================
-- حسابات المشاريع — قاعدة البيانات (Supabase)
-- بيتنفذ مرة واحدة في SQL Editor على مشروع Supabase جديد وفاضي.
-- ============================================================

-- الأدمن العام: الإيميلات اللي تقدر تعمل مشاريع جديدة
create table if not exists app_admins (email text primary key);

create table if not exists projects (
  id bigint generated always as identity primary key,
  name text not null,
  client text,
  status text not null default 'active' check (status in ('active','done','cancelled')),
  created_at timestamptz default now()
);

-- سعر العقد في جدول لوحده عشان الصنايعي ميشوفهوش
create table if not exists project_finance (
  project_id bigint primary key references projects(id) on delete cascade,
  contract_price numeric not null default 0
);

-- أفراد المشروع: admin (مدير) / partner (شريك في المكسب والخسارة) / worker (صنايعي بيسجل مصاريف)
create table if not exists project_members (
  project_id bigint references projects(id) on delete cascade,
  email text not null,
  role text not null check (role in ('admin','partner','worker')),
  share_pct numeric check (share_pct is null or (share_pct >= 0 and share_pct <= 100)),
  added_at timestamptz default now(),
  primary key (project_id, email)
);

-- تصنيفات كل مشروع + المخطط ليها
create table if not exists categories (
  id bigint generated always as identity primary key,
  project_id bigint not null references projects(id) on delete cascade,
  name text not null,
  icon text default '📦',
  color text default '#64748b',
  planned numeric
);

create table if not exists expenses (
  id bigint generated always as identity primary key,
  project_id bigint not null references projects(id) on delete cascade,
  category_id bigint references categories(id) on delete set null,
  amount numeric not null check (amount > 0),
  note text,
  spent_by text not null default (auth.jwt()->>'email'),
  receipt_path text,
  created_by text not null default (auth.jwt()->>'email'),
  spent_at timestamptz not null default now()
);

-- دفعات العميل
create table if not exists payments (
  id bigint generated always as identity primary key,
  project_id bigint not null references projects(id) on delete cascade,
  amount numeric not null check (amount > 0),
  note text,
  paid_at timestamptz not null default now()
);

-- العهدة: فلوس اتسلمت لفرد يصرف منها
create table if not exists advances (
  id bigint generated always as identity primary key,
  project_id bigint not null references projects(id) on delete cascade,
  to_email text not null,
  amount numeric not null check (amount > 0),
  note text,
  given_at timestamptz not null default now()
);

-- ---------- دوال الصلاحيات ----------
create or replace function me() returns text language sql stable as $$ select lower(auth.jwt()->>'email') $$;

create or replace function my_role(pid bigint) returns text
language sql stable security definer set search_path = public as $$
  select role from project_members where project_id = pid and lower(email) = me();
$$;
create or replace function is_member(pid bigint) returns boolean language sql stable as $$ select my_role(pid) is not null $$;
create or replace function is_pm(pid bigint) returns boolean language sql stable as $$ select my_role(pid) = 'admin' $$;
-- يشوف الماليات (سعر العقد، الدفعات، كل المصاريف): المدير والشريك
create or replace function sees_money(pid bigint) returns boolean language sql stable as $$ select my_role(pid) in ('admin','partner') $$;

create or replace function is_app_admin() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from app_admins where lower(email) = me());
$$;

-- إنشاء مشروع: بيعمل المشروع + السعر + يضيفك مدير + تصنيفات افتراضية
create or replace function create_project(p_name text, p_client text, p_price numeric)
returns bigint language plpgsql security definer set search_path = public as $$
declare pid bigint;
begin
  if not is_app_admin() then raise exception 'مش مسموحلك تعمل مشاريع'; end if;
  insert into projects (name, client) values (p_name, p_client) returning id into pid;
  insert into project_finance values (pid, coalesce(p_price, 0));
  insert into project_members (project_id, email, role) values (pid, me(), 'admin');
  insert into categories (project_id, name, icon, color) values
    (pid, 'أجهزة ومعدات', '🔧', '#4f46e5'), (pid, 'خامات', '📦', '#0891b2'),
    (pid, 'مواصلات', '🚕', '#f59e0b'), (pid, 'إقامة', '🏨', '#8b5cf6'),
    (pid, 'أكل', '🍽️', '#16a34a'), (pid, 'عمالة', '👷', '#e11d48'), (pid, 'متنوعة', '🧾', '#64748b');
  return pid;
end $$;

-- ---------- RLS ----------
alter table app_admins enable row level security;
alter table projects enable row level security;
alter table project_finance enable row level security;
alter table project_members enable row level security;
alter table categories enable row level security;
alter table expenses enable row level security;
alter table payments enable row level security;
alter table advances enable row level security;

create policy "self" on app_admins for select to authenticated using (lower(email) = me());

create policy "read" on projects for select to authenticated using (is_member(id));
create policy "edit" on projects for update to authenticated using (is_pm(id)) with check (is_pm(id));
create policy "del"  on projects for delete to authenticated using (is_pm(id));

create policy "read" on project_finance for select to authenticated using (sees_money(project_id));
create policy "edit" on project_finance for update to authenticated using (is_pm(project_id)) with check (is_pm(project_id));

create policy "read" on project_members for select to authenticated using (is_member(project_id));
create policy "manage" on project_members for all to authenticated using (is_pm(project_id)) with check (is_pm(project_id));

create policy "read" on categories for select to authenticated using (is_member(project_id));
create policy "manage" on categories for all to authenticated using (is_pm(project_id)) with check (is_pm(project_id));

-- المصاريف: المدير والشريك بيشوفوا الكل؛ الصنايعي بيشوف ويعدل اللي صرفه هو بس
create policy "read" on expenses for select to authenticated
  using (sees_money(project_id) or (is_member(project_id) and lower(spent_by) = me()));
create policy "add" on expenses for insert to authenticated
  with check (is_pm(project_id) or (is_member(project_id) and lower(spent_by) = me()));
create policy "edit" on expenses for update to authenticated
  using (is_pm(project_id) or (is_member(project_id) and lower(spent_by) = me()))
  with check (is_pm(project_id) or (is_member(project_id) and lower(spent_by) = me()));
create policy "del" on expenses for delete to authenticated
  using (is_pm(project_id) or (is_member(project_id) and lower(spent_by) = me()));

create policy "read" on payments for select to authenticated using (sees_money(project_id));
create policy "manage" on payments for all to authenticated using (is_pm(project_id)) with check (is_pm(project_id));

create policy "read" on advances for select to authenticated
  using (sees_money(project_id) or (is_member(project_id) and lower(to_email) = me()));
create policy "manage" on advances for all to authenticated using (is_pm(project_id)) with check (is_pm(project_id));

grant select, insert, update, delete on all tables in schema public to authenticated;
grant execute on function create_project(text, text, numeric) to authenticated;

alter publication supabase_realtime add table projects, project_finance, project_members, categories, expenses, payments, advances;

-- ---------- صور الفواتير (Storage) ----------
-- المسار: <project_id>/<اسم الملف>.jpg
insert into storage.buckets (id, name, public) values ('receipts', 'receipts', false) on conflict do nothing;
create policy "receipts read" on storage.objects for select to authenticated
  using (bucket_id = 'receipts' and is_member(((storage.foldername(name))[1])::bigint));
create policy "receipts add" on storage.objects for insert to authenticated
  with check (bucket_id = 'receipts' and is_member(((storage.foldername(name))[1])::bigint));
create policy "receipts del" on storage.objects for delete to authenticated
  using (bucket_id = 'receipts' and is_pm(((storage.foldername(name))[1])::bigint));

-- ---------- أول مرة: حط إيميلك هنا عشان تقدر تعمل مشاريع ----------
-- insert into app_admins values ('your-email@example.com');
