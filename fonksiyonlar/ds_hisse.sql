CREATE OR REPLACE FUNCTION public.ds_hisse(v bigint)
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
-- tradelab #58: TradeLab csd4_fill mantığı (yalnız tarama kısmı), 2025-01-01 sonrası adaylar
declare n int;
begin
  insert into ds_ham (permaticker,d,o,h,l,c,pc,atr,rvol,seviye,n_dip,dipler,ma200,ma200p,cr20,x10,tekrar,c11,ndown,hi252,lo252,hesap)
  with b as materialized (select date, open*closeadj/close o, high*closeadj/close h, low*closeadj/close l, closeadj c, volume vol
       from sh_sep where permaticker = v and close > 0 and closeadj > 0 and date >= '2022-06-01'),
  r as materialized (select *, row_number() over (order by date) rn, lag(c) over (order by date) pc from b),
  r2 as (select *, avg(greatest(h-l, abs(h-pc), abs(l-pc))) over (order by rn rows between 19 preceding and current row) atr20,
        avg(c) over (order by rn rows between 199 preceding and current row) ma200,
        case when c < pc then 1 else 0 end dn from r),
  u as materialized (select *, lag(atr20) over (order by rn) atrp, lag(ma200, 60) over (order by rn) ma200p,
        avg(vol) over (order by rn rows between 20 preceding and 1 preceding) v20,
        min(l) over (order by rn rows between 5 preceding and 1 preceding) lmin_once, min(l) over (order by rn rows between 1 following and 5 following) lmin_sonra,
        max(c) over (order by rn rows between 20 preceding and 1 preceding) / nullif(min(c) over (order by rn rows between 20 preceding and 1 preceding), 0) - 1 cr20,
        lead(date, 10) over (order by rn) x10, lag(c, 11) over (order by rn) c11,
        sum(dn) over (order by rn rows between 10 preceding and 1 preceding) ndown,
        max(c) over (order by rn rows between 252 preceding and 1 preceding) hi252, min(c) over (order by rn rows between 252 preceding and 1 preceding) lo252 from r2),
  piv as materialized (select rn, date, l from u where l < lmin_once and l < lmin_sonra),
  cand as materialized (select * from u where date >= '2024-10-01' and v20 > 0 and vol/v20 >= 2 and atrp > 0 and rn > 270),
  bant as (select c.rn crn, a.rn arn, a.l al, m.rn mrn, m.date mdate, lag(m.rn) over (partition by c.rn, a.rn order by m.rn) prn
           from cand c join piv a on a.rn between c.rn - 250 and c.rn - 6
           join piv m on m.rn between c.rn - 250 and c.rn - 6 and m.l between a.l and a.l + 0.5 * c.atrp),
  kume as (select crn, arn, max(al) seviye, count(*) filter (where prn is null or mrn - prn >= 10) n_dip, array_agg(mdate order by mrn) dipler, min(mrn) ilk_rn
           from bant group by crn, arn),
  uygun as (select k.crn, k.seviye, k.n_dip, k.dipler, c.*,
                   row_number() over (partition by k.crn order by k.seviye desc) sira from kume k join cand c on c.rn = k.crn
            where k.n_dip >= 3 and c.pc > k.seviye and c.l <= k.seviye - c.atrp and c.l >= k.seviye - 3 * c.atrp
              and not exists (select 1 from u x where x.rn >= k.ilk_rn and x.rn < k.crn and x.l < k.seviye)),
  g1 as (select *, lag(crn) over (order by crn) onceki from uygun where sira = 1)
  select v, g.date, g.o, g.h, g.l, g.c, g.pc, g.atrp, g.vol/g.v20, g.seviye, g.n_dip::int, g.dipler, g.ma200, g.ma200p, g.cr20, g.x10,
         coalesce(g.crn - g.onceki <= 20, false), g.c11, g.ndown::int, g.hi252, g.lo252, now()
  from g1 g where g.date >= '2025-01-01'
  on conflict (permaticker, d) do update set o=excluded.o,h=excluded.h,l=excluded.l,c=excluded.c,pc=excluded.pc,atr=excluded.atr,rvol=excluded.rvol,
    seviye=excluded.seviye,n_dip=excluded.n_dip,dipler=excluded.dipler,ma200=excluded.ma200,ma200p=excluded.ma200p,cr20=excluded.cr20,x10=excluded.x10,
    tekrar=excluded.tekrar,c11=excluded.c11,ndown=excluded.ndown,hi252=excluded.hi252,lo252=excluded.lo252,hesap=now();
  get diagnostics n = row_count;
  return n;
end $function$;
