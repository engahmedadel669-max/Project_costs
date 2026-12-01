-- حالة "دراسة" + لون لكل مشروع (إضافات بس — مفيش مسح أو تعديل للداتا الموجودة)
alter table projects drop constraint if exists projects_status_check;
alter table projects add constraint projects_status_check check (status in ('study','active','done','cancelled'));
alter table projects add column if not exists color text default '#0f766e';
