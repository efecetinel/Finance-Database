CREATE OR REPLACE FUNCTION public.sp500_match_list()
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select coalesce(jsonb_agg(jsonb_build_object('rid',m.rid,'ticker',m.ticker,'start',m.start_date,'end',m.end_date,
    'code', coalesce(p.secim, '— (2000 öncesi ya da eşleşme yok)'),'name',coalesce(p.isim, m.name),
    'first',m.first_date,'last',m.last_date,'cov',round(m.cov*100),'grup',m.grup,'adaylar',m.adaylar) order by m.grup, m.ticker, m.start_date),'[]'::jsonb)
  from sp500_match m left join lateral (
    select case when count(*)>1 then string_agg(x.code || ' (' || to_char(x.date_from,'YYYY') || '–' || to_char(x.date_to,'YYYY') || ')', ', ' order by x.date_from)
                else max(x.code) end secim,
           string_agg(s.name, ' → ' order by x.date_from) isim
    from sp500_periods x join symbols s on s.id=x.symbol_id where x.rid=m.rid) p on true $function$;
