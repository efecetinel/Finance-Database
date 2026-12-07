CREATE OR REPLACE FUNCTION public.split_realign(p_symbol bigint)
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
declare s record; t record; n int := 0;
begin
  -- 2026-11-12: split tarihi fiyattaki sıçramadan birkaç gün kayık olabiliyor (AV ile teyitli ters split'ler "fiyatta yok" sayılıyordu).
  -- ±5 işlem günü içinde split oranına en çok uyan günü bul; uyum iyiyse tarihi oraya taşı ve in_price=true yap.
  for s in select * from corp_splits where symbol_id=p_symbol and kind='split' and factor>0 and factor<>1 loop
    select d.date, abs(ln(d.pc/d.close) - ln(s.factor)) err into t from
      (select date, close, lag(close) over (order by date) pc from daily_bars where symbol_id=p_symbol and date between s.date-10 and s.date+10 and close>0) d
      where d.pc>0 order by abs(ln(d.pc/d.close) - ln(s.factor)) limit 1;
    if t.date is not null and t.err < 0.3*abs(ln(s.factor)) then
      if t.date <> s.date and not exists (select 1 from corp_splits x where x.symbol_id=p_symbol and x.date=t.date and x.kind=s.kind) then
        update corp_splits set date=t.date, in_price=true where symbol_id=p_symbol and date=s.date and kind=s.kind;
      else
        update corp_splits set in_price=true where symbol_id=p_symbol and date=s.date and kind=s.kind;
      end if;
      n := n+1;
    end if;
  end loop;
  return n;
end $function$;
