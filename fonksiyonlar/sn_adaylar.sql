CREATE OR REPLACE FUNCTION public.sn_adaylar(p_ticker text, p_pt bigint, p_d0d date)
 RETURNS text[]
 LANGUAGE plpgsql
 STABLE
AS $function$
-- Q'yu atma yalnız borsadan çıkmış hissede (ARQ → AR yanlış eşleşmesi, 1 Ara 2026)
declare v text[] := array[p_ticker]; v_eski text;
begin
  if p_ticker ~ 'Q$' and length(p_ticker) > 1
     and exists (select 1 from sh_tickers2 t where t.permaticker = p_pt and t.isdelisted = 'Y') then
    v := v || left(p_ticker, -1);
  end if;
  select a.contraticker into v_eski from sh_actions a
   where a.ticker = p_ticker and a.action = 'tickerchangefrom' and a.date > p_d0d order by a.date limit 1;
  if v_eski is not null then v := v || v_eski; end if;
  if p_ticker ~ '[0-9]$' then v := v || regexp_replace(p_ticker, '[0-9]+$', ''); end if;
  select array_agg(x order by o) into v from (select x, min(o) o from unnest(v) with ordinality u(x,o) where x is not null and x <> '' group by x) s;
  return v;
end $function$;
