CREATE OR REPLACE FUNCTION public.sh_gece_parse(p_k text)
 RETURNS integer
 LANGUAGE plpgsql
 SET statement_timeout TO '0'
AS $function$
declare v_tur text := split_part(p_k, '_', 2); h text[]; n int := 0;
begin
  select sh_csv(split_part(content, E'\n', 1)) into h from sh_raw where k = p_k;
  if h is null then return 0; end if;

  if v_tur = 'tickers' then
    with x as (select sh_csv(l) a from sh_raw r, unnest(string_to_array(r.content, E'\n')) with ordinality u(l, o) where r.k = p_k and o > 1 and l <> ''),
    y as (
      select distinct on (a[array_position(h,'permaticker')])
        nullif(a[array_position(h,'permaticker')],'')::bigint permaticker, a[array_position(h,'ticker')] ticker, a[array_position(h,'name')] nm,
        a[array_position(h,'exchange')] exchange, a[array_position(h,'isdelisted')] = 'Y' isdelisted, a[array_position(h,'category')] category,
        nullif(a[array_position(h,'cusips')],'') cusips, nullif(a[array_position(h,'siccode')],'') siccode, nullif(a[array_position(h,'sicsector')],'') sicsector,
        nullif(a[array_position(h,'sicindustry')],'') sicindustry, nullif(a[array_position(h,'famaindustry')],'') famaindustry, nullif(a[array_position(h,'sector')],'') sector,
        nullif(a[array_position(h,'industry')],'') industry, nullif(a[array_position(h,'scalemarketcap')],'') scalemarketcap, nullif(a[array_position(h,'relatedtickers')],'') relatedtickers,
        nullif(a[array_position(h,'currency')],'') currency, nullif(a[array_position(h,'location')],'') location,
        nullif(a[array_position(h,'firstpricedate')],'')::date firstpricedate, nullif(a[array_position(h,'lastpricedate')],'')::date lastpricedate,
        nullif(a[array_position(h,'secfilings')],'') secfilings
      from x where coalesce(a[array_position(h,'table')], 'stocks') in ('stocks','SEP')
      order by a[array_position(h,'permaticker')], a[array_position(h,'lastupdated')] desc nulls last)
    insert into sh_tickers2 (permaticker,ticker,name,exchange,isdelisted,category,cusips,siccode,sicsector,sicindustry,famaindustry,sector,industry,scalemarketcap,relatedtickers,currency,location,firstpricedate,lastpricedate,secfilings,cik)
    select permaticker,ticker,nm,exchange,isdelisted,category,cusips,siccode,sicsector,sicindustry,famaindustry,sector,industry,scalemarketcap,relatedtickers,currency,location,firstpricedate,lastpricedate,secfilings,
           substring(secfilings from 'CIK=0*([0-9]+)')::bigint
    from y where permaticker is not null
    on conflict (permaticker) do update set ticker=excluded.ticker, name=excluded.name, exchange=excluded.exchange, isdelisted=excluded.isdelisted, category=excluded.category,
      cusips=excluded.cusips, siccode=excluded.siccode, sicsector=excluded.sicsector, sicindustry=excluded.sicindustry, famaindustry=excluded.famaindustry, sector=excluded.sector,
      industry=excluded.industry, scalemarketcap=excluded.scalemarketcap, relatedtickers=excluded.relatedtickers, currency=excluded.currency, location=excluded.location,
      firstpricedate=excluded.firstpricedate, lastpricedate=excluded.lastpricedate, secfilings=excluded.secfilings, cik=coalesce(excluded.cik, sh_tickers2.cik)
    where row(sh_tickers2.ticker, sh_tickers2.name, sh_tickers2.exchange, sh_tickers2.isdelisted, sh_tickers2.category, sh_tickers2.siccode, sh_tickers2.sector, sh_tickers2.industry, sh_tickers2.scalemarketcap, sh_tickers2.firstpricedate, sh_tickers2.lastpricedate)
      is distinct from row(excluded.ticker, excluded.name, excluded.exchange, excluded.isdelisted, excluded.category, excluded.siccode, excluded.sector, excluded.industry, excluded.scalemarketcap, excluded.firstpricedate, excluded.lastpricedate);
    get diagnostics n = row_count;

  elsif v_tur = 'actions' then
    with x as (select sh_csv(l) a from sh_raw r, unnest(string_to_array(r.content, E'\n')) with ordinality u(l, o) where r.k = p_k and o > 1 and l <> ''),
    y as (select distinct a[array_position(h,'date')]::date d, a[array_position(h,'action')] act, a[array_position(h,'ticker')] tk, nullif(a[array_position(h,'name')],'N/A') nm,
            nullif(nullif(a[array_position(h,'value')],''),'N/A') vt, nullif(a[array_position(h,'contraticker')],'N/A') ct, nullif(a[array_position(h,'contraname')],'N/A') cn from x)
    insert into sh_actions(date, action, ticker, name, value_txt, contraticker, contraname, value)
    select d, act, tk, nm, vt, ct, cn, case when vt ~ '^-?[0-9.]+([eE][-+]?[0-9]+)?$' then vt::float8 end from y
    where not exists (select 1 from sh_actions s where s.ticker = y.tk and s.date = y.d and s.action = y.act and s.name is not distinct from y.nm
                        and s.value_txt is not distinct from y.vt and s.contraticker is not distinct from y.ct and s.contraname is not distinct from y.cn);
    get diagnostics n = row_count;

  elsif v_tur = 'events' then
    with x as (select sh_csv(l) a from sh_raw r, unnest(string_to_array(r.content, E'\n')) with ordinality u(l, o) where r.k = p_k and o > 1 and l <> ''),
    y as (select distinct on (a[array_position(h,'ticker')], a[array_position(h,'date')]) a[array_position(h,'ticker')] tk, a[array_position(h,'date')]::date d, a[array_position(h,'eventcodes')] codes
          from x where ('|'||a[array_position(h,'eventcodes')]||'|') like '%|22|%')
    insert into sh_ea(permaticker, ticker, date, codes)
    select (select t.permaticker from sh_tickers2 t where t.ticker = y.tk order by t.isdelisted, t.lastpricedate desc nulls last limit 1), tk, d, codes from y
    on conflict (ticker, date) do update set codes = excluded.codes, permaticker = coalesce(excluded.permaticker, sh_ea.permaticker)
    where sh_ea.codes is distinct from excluded.codes or sh_ea.permaticker is null;
    get diagnostics n = row_count;

  elsif v_tur = 'fund' then
    with x as (select sh_csv(l) a from sh_raw r, unnest(string_to_array(r.content, E'\n')) with ordinality u(l, o) where r.k = p_k and o > 1 and l <> ''),
    y as (select distinct on (a[array_position(h,'ticker')], a[array_position(h,'calendardate')], a[array_position(h,'date')]) a
          from x order by a[array_position(h,'ticker')], a[array_position(h,'calendardate')], a[array_position(h,'date')], a[array_position(h,'lastupdated')] desc)
    insert into sh_fund(permaticker,ticker,calendardate,date,reportperiod,lastupdated,eps,epsdil,epsusd,netinccmn,revenue,sharesbas,shareswa,shareswadil,sharefactor,ncfcommon,marketcap,price)
    select (select t.permaticker from sh_tickers2 t where t.ticker = a[array_position(h,'ticker')] order by t.isdelisted, t.lastpricedate desc nulls last limit 1),
      a[array_position(h,'ticker')], a[array_position(h,'calendardate')]::date, a[array_position(h,'date')]::date,
      nullif(a[array_position(h,'reportperiod')],'')::date, nullif(a[array_position(h,'lastupdated')],'')::date,
      nullif(a[array_position(h,'eps')],'')::numeric, nullif(a[array_position(h,'epsdil')],'')::numeric, nullif(a[array_position(h,'epsusd')],'')::numeric,
      nullif(a[array_position(h,'netinccmn')],'')::numeric, nullif(a[array_position(h,'revenue')],'')::numeric, nullif(a[array_position(h,'sharesbas')],'')::numeric,
      nullif(a[array_position(h,'shareswa')],'')::numeric, nullif(a[array_position(h,'shareswadil')],'')::numeric, nullif(a[array_position(h,'sharefactor')],'')::numeric,
      nullif(a[array_position(h,'ncfcommon')],'')::numeric, nullif(a[array_position(h,'marketcap')],'')::numeric, nullif(a[array_position(h,'price')],'')::numeric
    from y
    on conflict (ticker, calendardate, date) do update set permaticker = coalesce(excluded.permaticker, sh_fund.permaticker), reportperiod = excluded.reportperiod,
      lastupdated = excluded.lastupdated, eps = excluded.eps, epsdil = excluded.epsdil, epsusd = excluded.epsusd, netinccmn = excluded.netinccmn, revenue = excluded.revenue,
      sharesbas = excluded.sharesbas, shareswa = excluded.shareswa, shareswadil = excluded.shareswadil, sharefactor = excluded.sharefactor, ncfcommon = excluded.ncfcommon,
      marketcap = excluded.marketcap, price = excluded.price
    where sh_fund.lastupdated is distinct from excluded.lastupdated;
    get diagnostics n = row_count;

  elsif v_tur = 'sp500' then
    with x as (select sh_csv(l) a from sh_raw r, unnest(string_to_array(r.content, E'\n')) with ordinality u(l, o) where r.k = p_k and o > 1 and l <> ''),
    y as (select distinct a[array_position(h,'date')]::date d, a[array_position(h,'action')] act, a[array_position(h,'ticker')] tk, a[array_position(h,'name')] nm,
            nullif(a[array_position(h,'contraticker')],'N/A') ct, nullif(a[array_position(h,'note')],'') note from x)
    insert into sh_sp500(date, action, ticker, name, contraticker, note)
    select d, act, tk, nm, ct, note from y
    where not exists (select 1 from sh_sp500 s where s.date = y.d and s.action = y.act and s.ticker = y.tk);
    get diagnostics n = row_count;
  end if;
  return n;
end $function$;
