CREATE OR REPLACE FUNCTION public.t79_year(y integer)
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
declare n int;
begin
 drop table if exists _b; drop table if exists _ev;
 create temp table _ev on commit drop as
 select q.* from q_ev q where q.d >= make_date(y,1,1) and q.d < make_date(y+1,1,1) and q.d <= '2026-07-31'
  and exists (select 1 from uni_sp500 s where s.symbol_id=q.symbol_id and s.start_date<=q.d and (s.end_date is null or s.end_date>q.d))
  and not (q.t='bilinmiyor' and to_char(q.d,'MM-DD') in ('03-31','06-30','09-30','12-31'))
  and not exists (select 1 from q_ev q2 where q2.symbol_id=q.symbol_id and q2.d < q.d and q2.d > q.d-45);
 create temp table _b on commit drop as
 select b.symbol_id, b.date, b.adj_close c, b.close rawc, b.volume, row_number() over (partition by b.symbol_id order by b.date) rn, max(b.date) over (partition by b.symbol_id) lastd
 from daily_bars b where b.symbol_id in (select symbol_id from _ev) and b.date between make_date(y,1,1)-10 and make_date(y+1,1,1)+100 and b.adj_close>0;
 create index on _b(symbol_id,rn); create index on _b(symbol_id,date); analyze _b;
 insert into t79_res
 with g as (select date, close from daily_bars where symbol_id=50659 and date between make_date(y,1,1)-10 and make_date(y+1,1,1)+100),
 lastb as (select symbol_id, max(rn) mrn, max(lastd) md from _b group by 1),
 e3 as (select ev.symbol_id, ev.d, ev.t, ev.est, ev.act,
   case when ev.t='seans öncesi' then f0.rn when ev.t='kapanış sonrası' then f1.rn
    else case when coalesce(f0.volume,0)>=coalesce(f1.volume,0) then f0.rn else f1.rn end end rrn
   from _ev ev
   left join lateral (select rn, volume from _b where _b.symbol_id=ev.symbol_id and _b.date>=ev.d order by date limit 1) f0 on true
   left join lateral (select rn, volume from _b where _b.symbol_id=ev.symbol_id and _b.date>ev.d order by date limit 1) f1 on true),
 e4 as (select e3.*, r.date rd, r.c c1, p.c c0, p.rawc rawc0, lb.mrn - e3.rrn left_n, lb.md,
   x5.c c5, x5.date d5, x20.c c20, x20.date d20, x60.c c60, x60.date d60
   from e3 join lastb lb on lb.symbol_id=e3.symbol_id
   join _b r on r.symbol_id=e3.symbol_id and r.rn=e3.rrn join _b p on p.symbol_id=e3.symbol_id and p.rn=e3.rrn-1
   join _b x5 on x5.symbol_id=e3.symbol_id and x5.rn=least(e3.rrn+5, lb.mrn)
   join _b x20 on x20.symbol_id=e3.symbol_id and x20.rn=least(e3.rrn+20, lb.mrn)
   join _b x60 on x60.symbol_id=e3.symbol_id and x60.rn=least(e3.rrn+60, lb.mrn))
 select symbol_id, d, t, rd,
  c1/c0 - (select g1.close from g g1 where g1.date<=rd order by g1.date desc limit 1)/(select g0.close from g g0 where g0.date<rd order by g0.date desc limit 1),
  case when left_n>=5 or md < '2026-10-01' then c5/c1 - (select close from g where date<=d5 order by date desc limit 1)/(select close from g where date<=rd order by date desc limit 1) end,
  case when left_n>=20 or md < '2026-10-01' then c20/c1 - (select close from g where date<=d20 order by date desc limit 1)/(select close from g where date<=rd order by date desc limit 1) end,
  case when left_n>=60 or md < '2026-10-01' then c60/c1 - (select close from g where date<=d60 order by date desc limit 1)/(select close from g where date<=rd order by date desc limit 1) end,
  est, act, rawc0
 from e4 where c1>0 and c0>0;
 get diagnostics n=row_count; return n;
end $function$;
