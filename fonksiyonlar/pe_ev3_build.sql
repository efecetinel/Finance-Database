CREATE OR REPLACE FUNCTION public.pe_ev3_build()
 RETURNS integer
 LANGUAGE plpgsql
 SET statement_timeout TO '0'
AS $function$
declare r record; lastp bigint := -1; lastd date;
begin
 if exists (select 1 from pg_tables where tablename='pe_ann3') then return 0; end if;
 create table if not exists pe_cal as select d::date date, (select min(i) from pe_td where pe_td.date >= d::date) ta from generate_series('2004-01-01'::date, '2026-12-31'::date, '1 day') d;
 create unique index if not exists pe_cal_d on pe_cal(date);
 create table if not exists pe_u as select distinct permaticker from us_univ where tier in ('micro','small','mid');
 -- 1) SEC 8-K / 8-K/A (2.02)
 create table if not exists pe_a_sec as
 select t.permaticker, (k.accept_raw::timestamptz at time zone 'America/New_York') et, k.form, 'sec'::text src
 from pe_8k2 k join sh_tickers2 t on t.cik=k.cik join pe_u u on u.permaticker=t.permaticker
 where k.filing_date between '2004-06-01' and '2026-08-31';
 alter table pe_a_sec add column if not exists d0 date;
 update pe_a_sec set d0 = case when et::time >= '16:00' then et::date+1 else et::date end;
 create index if not exists pe_a_sec_pd on pe_a_sec(permaticker, d0);
 -- 2) Sharadar kod 22, SEC'te ±3 gün karşılığı yoksa
 create table if not exists pe_a_sha as
 select a.permaticker, a.date::timestamp et, null::text form, 'sharadar'::text src, a.date d0
 from sh_ea a join pe_u u on u.permaticker=a.permaticker
 where a.codes ~ '(^|\|)22(\||$)' and a.date between '2004-06-01' and '2026-08-31'
   and not exists (select 1 from pe_a_sec s where s.permaticker=a.permaticker and s.d0 between a.date-3 and a.date+4);
 create table if not exists pe_ann2 as
 with c as (select permaticker, et, form, src, d0 from pe_a_sec union all select permaticker, et, form, src, d0 from pe_a_sha),
 d as (select c.*, cal.ta from c join pe_cal cal on cal.date=c.d0)
 select d.*, case when d.src='sec' then d.ta else
   (select case when coalesce(v1.volume,0) > coalesce(v0.volume,0) then d.ta+1 else d.ta end
    from pe_td x0 join pe_td x1 on x1.i=x0.i+1 left join sh_sep v0 on v0.permaticker=d.permaticker and v0.date=x0.date
    left join sh_sep v1 on v1.permaticker=d.permaticker and v1.date=x1.date where x0.i=d.ta) end t0
 from d where d.ta is not null;
 insert into runner_settings(key,value) values ('pe_ev3_step', 'ann2 '||now()) on conflict (key) do update set value=excluded.value;
 -- 3) Çeyrek kuralı (Efe, 20 Kasım): ilk açıklama olay; sonraki 60 gün içindekiler (asıl bilanço, 8-K/A) sayılmaz
 create table pe_ann3 (permaticker bigint, t0 int, et timestamp, form text, src text, n_merged int default 1, primary key (permaticker, t0));
 for r in select a.permaticker, a.t0, min(a.et) et, min(a.form) form, min(a.src) src, (select date from pe_td where i=a.t0) d from pe_ann2 a where a.t0 is not null group by a.permaticker, a.t0 order by a.permaticker, a.t0 loop
   if r.permaticker <> lastp or r.d > lastd + 60 then
     insert into pe_ann3(permaticker, t0, et, form, src) values (r.permaticker, r.t0, r.et, r.form, r.src);
     lastp := r.permaticker; lastd := r.d;
   else
     update pe_ann3 set n_merged = n_merged + 1 where permaticker=lastp and t0=(select max(t0) from pe_ann3 where permaticker=lastp);
   end if;
 end loop;
 insert into runner_settings(key,value) values ('pe_ev3_step', 'ann3 '||now()) on conflict (key) do update set value=excluded.value;
 return 1;
end $function$;
