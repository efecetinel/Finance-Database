CREATE OR REPLACE FUNCTION public.mc_br_all_run()
 RETURNS void
 LANGUAGE plpgsql
 SET statement_timeout TO '0'
AS $function$
begin
  create table if not exists mc_br_all as
  with b as (select u.year, u.tier, u.symbol_id, u.rank_date rd, u.cik, u.close, u.mcap, u.adv,
    (select row(s.d, s.shares)::text from sec_cc_shares s where s.cik=lpad(u.cik::text,10,'0') and s.d<=u.rank_date and s.d>u.rank_date-200 and s.shares>0 order by s.d desc, s.filed desc limit 1) pre,
    (select row(s.d, s.shares)::text from sec_cc_shares s where s.cik=lpad(u.cik::text,10,'0') and s.d>u.rank_date and s.d<u.rank_date+200 and s.shares>0 order by s.d, s.filed limit 1) post
   from universe_ms2 u),
  c as (select b.*, split_part(trim(both '()' from pre),',',1)::date pre_d, split_part(trim(both '()' from pre),',',2)::numeric pre_s,
     split_part(trim(both '()' from post),',',1)::date post_d, split_part(trim(both '()' from post),',',2)::numeric post_s from b)
  select c.*,
   c.pre_s * coalesce((select exp(sum(ln(f.factor))) from corp_splits f where f.symbol_id=c.symbol_id and f.kind='split' and f.factor>0 and f.date>c.pre_d and f.date<=c.rd),1) pre_adj,
   c.post_s / coalesce((select exp(sum(ln(f.factor))) from corp_splits f where f.symbol_id=c.symbol_id and f.kind='split' and f.factor>0 and f.date>c.rd and f.date<=c.post_d),1) post_adj
  from c;
  insert into runner_settings(key,value,updated_at) values ('mc_br_all','bitti',now()) on conflict (key) do update set value='bitti', updated_at=now();
end $function$;
