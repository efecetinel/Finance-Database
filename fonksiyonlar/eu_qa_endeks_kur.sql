CREATE OR REPLACE FUNCTION public.eu_qa_endeks_kur()
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
declare p record; n int;
begin
  for p in select * from (values ('GDAXI','XETRA',40,true),('FTSE','LSE',100,false),('FCHI','PA',40,false),('AEX','AS',25,false),
                                 ('FTSEMIB','MI',40,false),('IBEX','MC',35,false),('SSMI','SW',20,false),('OMXS30','ST',30,false)) v(kod, ex, adet, toplam) loop
    insert into public.eu_qa_endeks_kar(kod, date, r_biz, n)
    select p.kod, d.date, sum(d.w * d.r) / sum(d.w), count(*)
    from (
      select b.date, u.w,
             case when p.toplam then (b.close*b.adj_factor) / nullif(lag(b.close*b.adj_factor) over w,0) - 1
                  else (b.close*b.split_factor) / nullif(lag(b.close*b.split_factor) over w,0) - 1 end r,
             lag(b.date) over w pd, u.yil
      from (select yil, symbol_id, piyasa_degeri_usd w from (
              select k.yil, k.symbol_id, k.piyasa_degeri_usd, row_number() over (partition by k.yil order by k.piyasa_degeri_usd desc) rn
              from public.eu_buyukluk k join public.symbols s on s.id=k.symbol_id
              where s.exchange=p.ex and k.evren and k.piyasa_degeri_usd > 0 and k.yil >= 2009) z where rn <= p.adet) u
      join public.daily_bars b on b.symbol_id=u.symbol_id and b.date > make_date(u.yil,5,31) - 10 and b.date <= make_date(u.yil+1,5,31)
      window w as (partition by u.yil, b.symbol_id order by b.date)) d
    where d.r is not null and d.date > make_date(d.yil,5,31) and d.date - d.pd <= 5 and abs(d.r) < 0.5
    group by d.date
    on conflict (kod, date) do update set r_biz=excluded.r_biz, n=excluded.n;
  end loop;
  update public.eu_qa_endeks_kar k set r_resmi = x.r from (
    select kod, date, close / nullif(lag(close) over (partition by kod order by date),0) - 1 r, date - lag(date) over (partition by kod order by date) g from public.eu_qa_endeks) x
  where x.kod=k.kod and x.date=k.date and x.g <= 5;
  get diagnostics n = row_count; return n;
end $function$;
