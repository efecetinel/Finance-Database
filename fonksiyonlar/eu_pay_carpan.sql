CREATE OR REPLACE FUNCTION public.eu_pay_carpan(p_sid bigint, p_d date)
 RETURNS double precision
 LANGUAGE sql
 STABLE
AS $function$
-- EODHD outstandingShares geçmişi çoğu hissede sonraki bölünmelere göre düzeltilmiş, bazılarında ham.
-- p_d'den sonraki her split için: hisse serisinde split etrafında pay sayısı split oranında sıçrıyorsa seri hamdır (çarpan 1),
-- sıçramıyorsa düzeltilmiştir (çarpan 1/oran). Veri yoksa düzeltilmiş varsayılır.
  select coalesce(exp(sum(ln(case when j.oran is not null and abs(ln(j.oran) - ln(x.factor)) < abs(ln(j.oran)) then 1 else 1/x.factor end))), 1)
  from public.corp_splits x
  join public.symbols s on s.id = x.symbol_id
  left join public.eu_aday a on a.ticker = s.extra->>'eodhd'
  left join lateral (
    select (select (v->>'shares')::float8 from jsonb_each(a.fund->'outstandingShares'->'quarterly') q(k,v) where (v->>'dateFormatted')::date > x.date and (v->>'dateFormatted')::date <= x.date + 200 and (v->>'shares')::float8 > 0 order by (v->>'dateFormatted')::date limit 1)
         / nullif((select (v->>'shares')::float8 from jsonb_each(a.fund->'outstandingShares'->'quarterly') q(k,v) where (v->>'dateFormatted')::date <= x.date and (v->>'dateFormatted')::date > x.date - 200 and (v->>'shares')::float8 > 0 order by (v->>'dateFormatted')::date desc limit 1),0) oran) j on true
  where x.symbol_id = p_sid and x.date > p_d and x.kind = 'split' and coalesce(x.in_price, true) and x.factor > 0 and x.factor <> 1
$function$;
