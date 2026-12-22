CREATE OR REPLACE FUNCTION public.bist_mali_duz(p_symbol bigint)
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
declare n int;
begin
  insert into bist_mali (symbol_id, donem, tur, tablo, kalem, eodhd_alan, deger, para_birimi, filing_date, filing_kaynak, donem_2023_sonrasi)
  select m.symbol_id, p.key::date, t.tur, k.tablo, k.kalem, k.eodhd_alan, (p.value->>k.eodhd_alan)::numeric, p.value->>'currency_symbol',
         coalesce(nullif(p.value->>'filing_date','')::date, b.rapor),
         case when nullif(p.value->>'filing_date','') is not null then 'eodhd_filing' when b.rapor is not null then 'bist_bilanco_ham' end,
         p.key::date >= '2023-01-01'
  from bist_mali_ham m
  cross join bist_mali_kalem k
  cross join (values ('ceyrek','quarterly'),('yil','yearly')) t(tur, jk)
  cross join lateral jsonb_each(m.ham->(case k.tablo when 'bilanco' then 'Financials::Balance_Sheet' when 'gelir' then 'Financials::Income_Statement' else 'Financials::Cash_Flow' end)->t.jk) p
  left join bist_bilanco_ham b on b.symbol_id=m.symbol_id and b.donem=p.key::date and b.rapor > b.donem
  where m.symbol_id=p_symbol and m.durum='bitti' and p.key ~ '^\d{4}-\d{2}-\d{2}$'
    and nullif(p.value->>k.eodhd_alan,'') is not null and (p.value->>k.eodhd_alan) ~ '^-?[0-9.eE+-]+$'
  on conflict (symbol_id, donem, tur, kalem) do update set deger=excluded.deger, para_birimi=excluded.para_birimi, filing_date=excluded.filing_date, filing_kaynak=excluded.filing_kaynak;
  get diagnostics n = row_count; return n;
end $function$;
