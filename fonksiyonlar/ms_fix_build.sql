CREATE OR REPLACE FUNCTION public.ms_fix_build()
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
declare n int; begin
truncate ms_mcap_fix;
with nr as (select symbol_id, percentile_cont(0.5) within group (order by r) nr from mc_chk where r between 0.8 and 5 group by 1),
sh as (select year, symbol_id, shares, lag(shares) over w ps, lead(shares) over w ns from universe_ms2 window w as (partition by symbol_id order by year)),
f as (select c.*, n.nr,
   (coalesce(abs(ln(sh.shares/sh.ps)),0) < ln(2) and coalesce(abs(ln(sh.shares/sh.ns)),0) < ln(2) and (sh.ps is not null or sh.ns is not null)) stable
  from mc_chk c left join nr n using (symbol_id) join sh using (year, symbol_id) where c.r<0.5 or c.r>20)
insert into ms_mcap_fix
select year, symbol_id,
  case when r<=0.01 then 1
       when r>=20 and nr is not null and abs(log(r/nr)-3*round(log(r/nr)/3))<0.5 and round(log(r/nr)/3)<>0 and stable then 1
       else coalesce(nr,1.3)/r end,
  case when r<=0.01 then 'float fazla (birim), bizimki tutuldu'
       when r>=20 and nr is not null and abs(log(r/nr)-3*round(log(r/nr)/3))<0.5 and round(log(r/nr)/3)<>0 and stable then 'float eksik (birim), bizimki tutuldu'
       else 'float oranına çekildi' end, r, nr
from f;
get diagnostics n=row_count; return n; end $function$;
