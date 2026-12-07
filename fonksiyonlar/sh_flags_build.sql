CREATE OR REPLACE FUNCTION public.sh_flags_build(y integer)
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
declare v_n int;
begin
  insert into sh_flags(permaticker,date,r,r_next,spy,kural)
  with s as (select permaticker, date, closeadj, close, high, low,
       closeadj/lag(closeadj) over w - 1 r, lead(closeadj) over w/closeadj - 1 r_next
     from sh_sep where date between make_date(y,1,1)-10 and make_date(y,12,31)+10 and closeadj>0 window w as (partition by permaticker order by date)),
  spy as (select b.date, b.close*b.adj_factor/lag(b.close*b.adj_factor) over (order by b.date)-1 m from daily_bars b join symbols x on x.id=b.symbol_id where x.code='SPY')
  select s.permaticker, s.date, s.r, s.r_next, spy.m,
    case when s.close > s.high*1.001 or s.close < s.low*0.999 then 'kapanis_aralik_disi' else 'tek_gun_sicrama' end
  from s left join spy on spy.date=s.date
  where s.date between make_date(y,1,1) and make_date(y,12,31)
    and ( (abs(s.r) > 0.15 and abs(s.r_next) > 0.15 and sign(s.r) <> sign(s.r_next)
           and abs(ln(1+s.r) + ln(1+s.r_next)) < 0.3*abs(ln(1+s.r)) and abs(coalesce(spy.m,0)) < 0.05)
       or (s.close > s.high*1.001 or s.close < s.low*0.999) )
  on conflict do nothing;
  get diagnostics v_n = row_count;
  return v_n;
end $function$;
