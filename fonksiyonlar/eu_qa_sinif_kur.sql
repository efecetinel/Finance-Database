CREATE OR REPLACE FUNCTION public.eu_qa_sinif_kur()
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
declare p record; n int := 0;
begin
  for p in with s as (select id, exchange, first_date f, last_date l, split_part(public.eu_ad_norm(name),' ',1) t from public.symbols
                      where market in ('UK hisse','Avrupa hisse') and first_date is not null)
           select a.id a, b.id b from s a join s b on a.exchange=b.exchange and a.t=b.t and a.id<b.id and length(a.t)>=4
             and least(a.l,b.l) - greatest(a.f,b.f) >= 60 loop
    insert into public.eu_qa_sinif
    select p.a, p.b, count(ra), corr(ra, rb), percentile_cont(0.5) within group (order by va), percentile_cont(0.5) within group (order by vb)
    from (select ln(ca / lag(ca) over w) ra, ln(cb / lag(cb) over w) rb, va, vb
          from (select ba.date, ba.close ca, bb.close cb, ba.close*coalesce(ba.volume,0) va, bb.close*coalesce(bb.volume,0) vb
                from public.daily_bars ba join public.daily_bars bb on bb.symbol_id=p.b and bb.date=ba.date
                where ba.symbol_id=p.a and ba.close>0 and bb.close>0 order by ba.date desc limit 251) x
          window w as (order by date)) y
    on conflict do nothing;
    n := n + 1;
  end loop;
  return n;
end $function$;
