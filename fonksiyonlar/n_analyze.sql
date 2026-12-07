CREATE OR REPLACE FUNCTION public.n_analyze()
 RETURNS void
 LANGUAGE plpgsql
AS $function$
begin
  drop table if exists n_all;
  create table n_all as
  select p.symbol_id, p.tn, extract(year from p.d)::int yr, p.r0,
    case when p.gap5=5 then sign(p.r0)*p.p5 end s5, case when p.gap20=20 then sign(p.r0)*p.p20 end s20,
    e.typ, (e.symbol_id is null and not exists (select 1 from n_anyev a where a.symbol_id=p.symbol_id and a.tn0 between p.tn-3 and p.tn+3)) ctl
  from n_px p left join n_ev e on e.symbol_id=p.symbol_id and e.tn0=p.tn
  where p.gap0=1 and p.c_prev>=5 and abs(exp(p.r0)-1)<=1 and p.d>='2019-01-01' and p.r0 is not null;
  delete from n_all where typ is null and not ctl;
  alter table n_all add column dec int;
  update n_all a set dec=z.dec from (select symbol_id, tn, ntile(10) over(partition by yr order by abs(r0)) dec from n_all) z where z.symbol_id=a.symbol_id and z.tn=a.tn;
  drop table if exists n_cm;
  create table n_cm as select yr, dec, avg(s5) c5, avg(s20) c20, count(*) n from n_all where ctl group by 1,2;
  drop table if exists n_evd;
  create table n_evd as select a.symbol_id, a.tn, a.yr, a.typ, a.r0, a.s5, a.s20, a.s5-c.c5 d5, a.s20-c.c20 d20,
    case when a.typ like 'analist%' then case when a.tn >= (select tn from n_tday where d>='2025-01-01' order by d limit 1) then 'kontrol' when a.tn >= (select tn from n_tday where d>='2022-04-01' order by d limit 1) then 'ana' end
         else case when a.yr>=2024 then 'kontrol' else 'ana' end end per
  from n_all a join n_cm c using(yr,dec) where a.typ is not null;
end $function$;
