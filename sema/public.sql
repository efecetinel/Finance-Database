--
-- PostgreSQL database dump
--



SET statement_timeout = 0;
SET lock_timeout = 0;
SET idle_in_transaction_session_timeout = 0;
SET transaction_timeout = 0;
SET client_encoding = 'UTF8';
SET standard_conforming_strings = on;
SELECT pg_catalog.set_config('search_path', '', false);
SET check_function_bodies = false;
SET xmloption = content;
SET client_min_messages = warning;
SET row_security = off;

--
-- Name: public; Type: SCHEMA; Schema: -; Owner: -
--

CREATE SCHEMA public;


--
-- Name: SCHEMA public; Type: COMMENT; Schema: -; Owner: -
--

COMMENT ON SCHEMA public IS 'standard public schema';


--
-- Name: abd_faiz_collect(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.abd_faiz_collect() RETURNS integer
    LANGUAGE plpgsql
    AS $$
-- Revizyon kuralı: kaynakta geçmiş değer farklıysa üzerine yazılmaz, veri_log'a "incelenecek" düşer.
-- İstisna (Efe, 9 Aralık 2026): fred:ICSA ve fred:PERMIT her yayında revize edilir → üzerine yazılır, eski değer veri_log'a.
declare r record; v_n int := 0; v_satir int; v_fark jsonb; v_yaz boolean;
begin
  for r in
    select i.id, i.kaynak, h.status_code, h.content, h.error_msg
      from public.abd_faiz_istek i join net._http_response h on h.id = i.req and h.created >= i.at - interval '2 minutes'
     where i.durum = 'gonderildi' and i.kaynak <> 'fed_ebp'
  loop
    begin
      if r.status_code <> 200 then raise exception 'HTTP %', r.status_code; end if;
      v_yaz := r.kaynak in ('fred:ICSA','fred:PERMIT');
      with p as (select * from public.abd_faiz_parse(r.kaynak, r.content)),
      fk as (select jsonb_agg(jsonb_build_array(p.kod, p.tarih, m.value, p.deger)) j
               from p join public.macro_series m on m.series_code = p.kod and m.date = p.tarih
              where abs(m.value - p.deger) > 0.0001),
      upd as (update public.macro_series m set value = p.deger from p
               where v_yaz and m.series_code = p.kod and m.date = p.tarih and abs(m.value - p.deger) > 0.0001 returning 1),
      ins as (insert into public.macro_series (series_code, date, value) select kod, tarih, deger from p
              on conflict (series_code, date) do nothing returning 1)
      select (select count(*) from ins), (select j from fk) into v_satir, v_fark;
      if v_fark is not null then
        insert into public.veri_log (kapsam, sorun, kanit, islem, gerekce, durum)
        values ('macro_series',
                case when v_yaz then 'Gece işi: revizyon yazıldı (' else 'Gece işi: kaynakta geçmiş değer farklı (' end || r.kaynak || ')',
                jsonb_build_object('farklar [kod,tarih,mevcut,kaynak]', v_fark),
                case when v_yaz then 'Üzerine yazıldı (eski değer kanıtta)' else 'Üzerine yazılmadı' end,
                case when v_yaz then 'abd_faiz_collect istisnası (Efe 9 Aralık)' else 'abd_faiz_collect kuralı (Efe 8 Aralık)' end,
                case when v_yaz then 'tamam' else 'incelenecek' end);
      end if;
      update public.abd_faiz_istek set durum = 'tamam', satir = v_satir, fark = coalesce(jsonb_array_length(v_fark), 0) where id = r.id;
    exception when others then
      update public.abd_faiz_istek set durum = 'hata', hata = left(coalesce(r.error_msg, sqlerrm), 300) where id = r.id;
    end;
    v_n := v_n + 1;
  end loop;
  return v_n;
end $$;


--
-- Name: abd_faiz_fire(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.abd_faiz_fire() RETURNS integer
    LANGUAGE plpgsql
    AS $$
declare v_yillar int[]; v_y int; v_key text; v_bas text; r record; v_n int := 0;
begin
  v_yillar := case when extract(month from current_date) = 1 then array[extract(year from current_date)::int - 1, extract(year from current_date)::int] else array[extract(year from current_date)::int] end;
  foreach v_y in array v_yillar loop
    insert into public.abd_faiz_istek (kaynak, url) values
      ('hazine_nominal', 'https://home.treasury.gov/resource-center/data-chart-center/interest-rates/daily-treasury-rates.csv/' || v_y || '/all?type=daily_treasury_yield_curve&field_tdr_date_value=' || v_y || '&page&_format=csv'),
      ('hazine_reel', 'https://home.treasury.gov/resource-center/data-chart-center/interest-rates/daily-treasury-rates.csv/' || v_y || '/all?type=daily_treasury_real_yield_curve&field_tdr_date_value=' || v_y || '&page&_format=csv');
  end loop;
  insert into public.abd_faiz_istek (kaynak, url) values ('nyfed_effr', 'https://markets.newyorkfed.org/api/rates/unsecured/effr/last/10.json');
  v_bas := to_char(current_date - 150, 'YYYY-MM-DD');
  insert into public.abd_faiz_istek (kaynak, url)
    select 'fred:' || s, 'https://api.stlouisfed.org/fred/series/observations?series_id=' || s || '&file_type=json&observation_start=' || v_bas
      from unnest(array['BAA10Y','BAA','AAA','DRTSCILM','DRIWCIL','MICH','EXPINF1YR','T10YIE','CPILFESL','LOANS','BUSLOANS','CPIAUCSL','MTSDS133FMS','GDP','FGDEF','A822RY2Q224SBEA','A823RY2Q224SBEA','A829RY2Q224SBEA','PERMIT','UNRATE','SAHMREALTIME','ICSA']) s;
  select value into v_key from public.runner_settings where key = 'fred_api_key';
  for r in select id, kaynak, url from public.abd_faiz_istek where durum = 'bekliyor' and kaynak <> 'fed_ebp' order by id for update skip locked loop
    update public.abd_faiz_istek
       set req = net.http_get(r.url || case when r.kaynak like 'fred:%' then '&api_key=' || v_key else '' end,
                              headers := '{"User-Agent":"Mozilla/5.0"}'::jsonb, timeout_milliseconds := 120000),
           at = now(), durum = 'gonderildi'
     where id = r.id;
    v_n := v_n + 1;
  end loop;
  return v_n;
end $$;


--
-- Name: abd_faiz_parse(text, text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.abd_faiz_parse(p_kaynak text, p_content text) RETURNS TABLE(kod text, tarih date, deger real)
    LANGUAGE sql IMMUTABLE
    AS $_$
  with hdr as (select string_to_array(replace(split_part(p_content, E'\n', 1), '"', ''), ',') h),
  csv as (select string_to_array(line, ',') f from regexp_split_to_table(p_content, E'\n') line where line ~ '^\d{2}/\d{2}/\d{4},'),
  nom(ad, kod) as (values ('1 Mo','DGS1MO'),('3 Mo','DGS3MO'),('6 Mo','DGS6MO'),('1 Yr','DGS1'),('2 Yr','DGS2'),('3 Yr','DGS3'),('5 Yr','DGS5'),('7 Yr','DGS7'),('10 Yr','DGS10'),('20 Yr','DGS20'),('30 Yr','DGS30')),
  reel(ad, kod) as (values ('5 YR','DFII5'),('10 YR','DFII10'))
  select n.kod, to_date(c.f[1], 'MM/DD/YYYY'), c.f[array_position(hdr.h, n.ad)]::real
    from csv c, hdr, nom n
   where p_kaynak = 'hazine_nominal' and array_position(hdr.h, n.ad) is not null and c.f[array_position(hdr.h, n.ad)] ~ '^-?[0-9]+(\.[0-9]+)?$'
  union all
  select r.kod, to_date(c.f[1], 'MM/DD/YYYY'), c.f[array_position(hdr.h, r.ad)]::real
    from csv c, hdr, reel r
   where p_kaynak = 'hazine_reel' and array_position(hdr.h, r.ad) is not null and c.f[array_position(hdr.h, r.ad)] ~ '^-?[0-9]+(\.[0-9]+)?$'
  union all
  select 'DFF', (e->>'effectiveDate')::date, (e->>'percentRate')::real
    from jsonb_array_elements(case when p_kaynak = 'nyfed_effr' then p_content::jsonb -> 'refRates' else '[]'::jsonb end) e
   where e->>'type' = 'EFFR' and e->>'percentRate' is not null
  union all
  select substr(p_kaynak, 6), (e->>'date')::date, (e->>'value')::real
    from jsonb_array_elements(case when p_kaynak like 'fred:%' then p_content::jsonb -> 'observations' else '[]'::jsonb end) e
   where e->>'value' ~ '^-?[0-9]+(\.[0-9]+)?$'
$_$;


--
-- Name: acc_a_build(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.acc_a_build() RETURNS void
    LANGUAGE plpgsql
    SET statement_timeout TO '0'
    AS $_$
declare rd date;
begin
  select max(date) into rd from daily_bars where symbol_id=50666 and date<'2026-06-01';
  drop table if exists acc_a;
  create table acc_a as
  with spc as (select distinct c.cik from sp_cik c join sp500_periods p on p.symbol_id=c.symbol_id where c.cik is not null and rd between p.date_from and coalesce(p.date_to,'9999-12-31')),
  base as (select distinct on (n.cik) n.cik, n.ticker, n.name, n.exch from sec_now n join univ_cik u on u.cik=n.cik where n.exch in ('NYSE','Nasdaq') and u.tur='işletme' and n.cik not in (select cik from spc) order by n.cik, n.ticker),
  mp as (select m.cik, y.id from univ_map m join symbols y on y.code=m.code and y.exchange='US' where m.cik in (select cik from base)),
  fp as (select mp.cik, min(d.date) first_px from mp join daily_bars d on d.symbol_id=mp.id group by mp.cik),
  lastb as (select mp.cik, d.symbol_id, d.date, d.close, d.volume, row_number() over (partition by d.symbol_id order by d.date desc) rn
            from mp join daily_bars d on d.symbol_id=mp.id and d.date<=rd and d.date>rd-45),
  av as (select cik, max(adv) adv, max(c) close from (select cik, symbol_id, avg(close*volume) adv, max(close) filter (where date=rd) c from lastb where rn<=20 group by cik, symbol_id) z group by cik)
  select b.*, b.cik in (select cik from universe_ms2 where year=2026) in_univ, b.cik in (select cik from mp) mapped, fp.first_px, av.adv, av.close,
    case when b.cik in (select cik from universe_ms2 where year=2026) then 'evrende'
         when b.cik not in (select cik from mp) then 'eşleşme yok'
         when fp.first_px is null then 'fiyat yok'
         when fp.first_px > rd then 'sıralamadan sonra listelendi'
         when av.close is null then 'sıralama günü fiyat yok'
         when av.adv < 5e5 then 'hacim < 500 bin $'
         else 'diğer' end neden
  from base b left join fp on fp.cik=b.cik left join av on av.cik=b.cik;
end $_$;


--
-- Name: add_yearly(bigint, text[], text[]); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.add_yearly(p_test bigint, keys text[], labels text[]) RETURNS void
    LANGUAGE plpgsql
    AS $$
declare rows jsonb; tbl jsonb;
begin
 select jsonb_agg(r order by yr) into rows from (
  select yr, jsonb_build_array(case when yr=2013 then '2013 (Tem–Ara)' when yr=2026 then '2026 (Kas ortasına kadar)' else yr::text end) ||
   (select jsonb_agg(coalesce((select case when t.ret<0 then '−%'||replace(to_char(abs(t.ret)*100,'FM9990.0'),'.',',') else '%'||replace(to_char(t.ret*100,'FM9990.0'),'.',',') end from yr_tab(keys) t where t.k=kk and t.yr=y.yr),'—') order by ord) from unnest(keys) with ordinality u(kk,ord)) r
  from (select distinct yr from yr_tab(keys)) y) z;
 tbl := jsonb_build_object('title','Yıl yıl getiri','cols', jsonb_build_array('Yıl') || to_jsonb(labels), 'rows', rows);
 update tests set result_table = jsonb_set(coalesce(result_table,'{"tables":[]}'::jsonb), '{tables}',
   (select coalesce(jsonb_agg(x),'[]'::jsonb) from jsonb_array_elements(coalesce(result_table->'tables','[]'::jsonb)) x where x->>'title' <> 'Yıl yıl getiri') || jsonb_build_array(tbl))
 where id=p_test;
end $$;


--
-- Name: adj_compute(bigint); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.adj_compute(p_symbol bigint) RETURNS integer
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare b record; sf float8 := 1; tf float8 := 1; vf float8 := 1; n int := 0;
begin
  perform splits_verify(p_symbol); perform split_realign(p_symbol); perform divs_verify(p_symbol);
  drop table if exists _adj; create temp table _adj(date date primary key, sf float8, tf float8, vf float8) on commit drop;
  for b in
    select d.date, d.close,
      coalesce((select exp(sum(ln(s.factor))) from corp_splits s where s.symbol_id=p_symbol and s.date > d.date and s.date <= d.next_date and s.kind='split' and s.in_price), 1) s_split,
      coalesce((select exp(sum(ln(s.factor))) from corp_splits s where s.symbol_id=p_symbol and s.date > d.date and s.date <= d.next_date and s.kind='split' and s.in_price and s.vol_raw), 1) s_vol,
      coalesce((select exp(sum(ln(s.factor))) from corp_splits s where s.symbol_id=p_symbol and s.date > d.date and s.date <= d.next_date and s.kind<>'split' and s.in_price), 1) s_spin,
      -- 2026-11-18: elle doğrulanmış düzeltmeler (corp_fix, gerekçe veri_log)
      coalesce((select exp(sum(ln(x.factor))) from corp_fix x where x.symbol_id=p_symbol and x.date > d.date and x.date <= d.next_date), 1) s_fix,
      coalesce((select sum(v.value) from corp_divs v where v.symbol_id=p_symbol and not v.ignored and v.date > d.date and v.date <= d.next_date), 0) d_next
    from (select date, close, lead(date) over (order by date) next_date from daily_bars where symbol_id=p_symbol) d
    order by d.date desc
  loop
    if b.s_split <> 1 then sf := sf / b.s_split; tf := tf / b.s_split; end if;
    if b.s_vol <> 1 then vf := vf * b.s_vol; end if;
    if b.s_spin <> 1 then tf := tf / b.s_spin; end if;
    if b.s_fix <> 1 then tf := tf / b.s_fix; end if;
    -- 2026-11-12: kapanışın yarısından büyük temettü fiyatla uyuşmuyor (katsayı eksiye düşüyordu, ör. WAST); uygulanmaz
    if b.d_next > 0 and b.close > 0 and b.d_next / b.close <= 0.5 then tf := tf * (1 - b.d_next / b.close); end if;
    insert into _adj values (b.date, sf, tf, vf);
    n := n + 1;
  end loop;
  update daily_bars d set split_factor = a.sf, adj_factor = a.tf, vol_factor = a.vf from _adj a where d.symbol_id=p_symbol and d.date=a.date;
  return n;
end $$;


--
-- Name: adj_fix_1118_run(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.adj_fix_1118_run() RETURNS void
    LANGUAGE plpgsql
    SET statement_timeout TO '0'
    AS $$
declare r record;
begin
 for r in select symbol_id from adj_fix_1118 where not done loop
   perform adj_compute(r.symbol_id);
   update adj_fix_1118 set done=true where symbol_id=r.symbol_id;
 end loop;
 insert into runner_settings(key,value,updated_at) values('adj_fix_1118_done',now()::text,now()) on conflict (key) do update set value=excluded.value, updated_at=now();
end $$;


--
-- Name: adj_neg_sweep(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.adj_neg_sweep() RETURNS void
    LANGUAGE plpgsql
    SET statement_timeout TO '0'
    AS $$
declare r record;
begin
  for r in select distinct symbol_id from daily_bars where adj_factor<=0 loop perform adj_compute(r.symbol_id); end loop;
  perform cron.unschedule('adj-neg');
end $$;


--
-- Name: arr_median(double precision[]); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.arr_median(a double precision[]) RETURNS double precision
    LANGUAGE sql IMMUTABLE
    AS $$
  select percentile_cont(0.5) within group (order by x) from unnest(a) x $$;


--
-- Name: atr_at(bigint, date); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.atr_at(p_symbol bigint, p_date date) RETURNS double precision
    LANGUAGE plpgsql STABLE
    AS $$
-- ATR14 (Wilder), p_date kapanışında, düzeltilmiş fiyat; son 400 gün üzerinden ısınma.
declare r record; pc float8; atr float8; n int := 0; tr float8;
begin
  for r in select high*adj_factor h, low*adj_factor l, close*adj_factor c from daily_bars where symbol_id=p_symbol and date<=p_date and date>p_date-600 and close>0 order by date loop
    n := n+1;
    if pc is not null then tr := greatest(r.h-r.l, abs(r.h-pc), abs(r.l-pc));
      if n <= 15 then atr := coalesce(atr,0) + tr/14.0; else atr := (atr*13+tr)/14.0; end if; end if;
    pc := r.c;
  end loop;
  return case when n >= 30 then atr end;
end $$;


--
-- Name: atr_mult_at(bigint, date); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.atr_mult_at(p_symbol bigint, p_date date) RETURNS double precision
    LANGUAGE plpgsql STABLE
    AS $$
-- (C/SMA50-1)/(ATR14/C), ATR Wilder; p_date kapanışında (düzeltilmiş fiyat). Test 88 sınıflaması için.
declare r record; pc float8; atr float8; n int := 0; tr float8; c float8; sma float8;
begin
  for r in select high*adj_factor h, low*adj_factor l, close*adj_factor c from daily_bars where symbol_id=p_symbol and date<=p_date and close>0 order by date loop
    n := n+1;
    if pc is not null then
      tr := greatest(r.h-r.l, abs(r.h-pc), abs(r.l-pc));
      if n <= 15 then atr := coalesce(atr,0) + tr/14.0; else atr := (atr*13+tr)/14.0; end if;
    end if;
    pc := r.c;
  end loop;
  if n < 50 or atr is null or atr<=0 then return null; end if;
  select avg(x.c) into sma from (select close*adj_factor c from daily_bars where symbol_id=p_symbol and date<=p_date and close>0 order by date desc limit 50) x;
  return (pc/sma-1)/(atr/pc);
end $$;


--
-- Name: atrx_list(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.atrx_list() RETURNS jsonb
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
 -- Katalog: test 85 sinyalleri (çarpan ≥ 10); bilanço günü ve bilanço sonrası uzaklaşmalar çıkarılır (Efe, 2026-11-11):
 -- sinyalden önceki 20 işlem günü içinde (sinyal günü dahil) bilanço açıklaması olanlar listelenmez
 select coalesce(jsonb_agg(jsonb_build_object('symbol_id',t.symbol_id,'code',t.code,'start',t.sig_date,'mult',round(t.mult::numeric,2),'entryDate',t.entry_date,'exitDate',t.exit_date) order by t.sig_date desc),'[]'::jsonb)
 from t85_res t
 where t.thr=10 and not exists (
   select 1 from eps_hist h where h.symbol_id=t.symbol_id and h.report_date <= t.sig_date
     and h.report_date >= (select min(d.date) from (select date from daily_bars b where b.symbol_id=t.symbol_id and b.date<=t.sig_date order by b.date desc limit 21) d)) $$;


--
-- Name: atrx_series(bigint, numeric); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.atrx_series(p_symbol bigint, p_thr numeric DEFAULT 10) RETURNS jsonb
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
-- Test 85 motoru (Katalog): hissenin düzeltilmiş günlük fiyatı + sinyal (down = short girişi sinyal günü) ve çıkış (up) işaretleri.
-- Çıktı: [tarih, açılış, yüksek, düşük, kapanış, olay]
select coalesce(jsonb_agg(jsonb_build_array(b.date, round((b.open*b.adj_factor)::numeric,4), round((b.high*b.adj_factor)::numeric,4), round((b.low*b.adj_factor)::numeric,4), round((b.close*b.adj_factor)::numeric,4),
  case when exists (select 1 from t85_trades t where t.thr=p_thr and t.symbol_id=p_symbol and t.sig_date=b.date) then 'down'
       when exists (select 1 from t85_trades t where t.thr=p_thr and t.symbol_id=p_symbol and t.exit_date=b.date) then 'up' end) order by b.date), '[]'::jsonb)
from daily_bars b where b.symbol_id=p_symbol and b.close>0 and b.adj_factor>0
$$;


--
-- Name: atrx_trades(numeric); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.atrx_trades(p_thr numeric DEFAULT 10) RETURNS jsonb
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
-- Test 85 işlemleri: [hisse, symbol_id, sinyal, çarpan, giriş tarihi, giriş, çıkış tarihi, çıkış, short getirisi (maliyet sonrası), SPY getirisi, dönem, max günlük |r|]
select coalesce(jsonb_agg(jsonb_build_array(code, symbol_id, sig_date, round(mult::numeric,2), entry_date, round(entry::numeric,4), exit_date, round(exitp::numeric,4),
  round(r21::numeric,5), round(spy21::numeric,5), per, round(maxabs::numeric,4)) order by sig_date desc), '[]'::jsonb)
from t85_res where thr=p_thr
$$;


--
-- Name: av19_tick(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.av19_tick() RETURNS integer
    LANGUAGE plpgsql
    AS $$
declare r record; k text := (select value from runner_settings where key='alphavantage_api_key'); c int := 0;
begin
  update av19 a set body=case when x.content ~ '^\s*[\{\[]' then x.content::jsonb else to_jsonb(x.content) end from net._http_response x where x.id=a.rid and a.body is null;
  update av19 set rid=null, body=null where body ? 'Information' and body->>'Information' ~* 'request|burst|spread';
  for r in select * from av19 where rid is null order by quarter='EARNINGS' desc, symbol_id, quarter limit 4 loop
    update av19 set sent_at=now(), rid=net.http_get('https://www.alphavantage.co/query?function='||case when r.quarter='EARNINGS' then 'EARNINGS&symbol='||r.q_symbol else 'EARNINGS_CALL_TRANSCRIPT&symbol='||r.q_symbol||'&quarter='||r.quarter end||'&apikey='||k) where symbol_id=r.symbol_id and quarter=r.quarter;
    c := c+1;
  end loop;
  if c=0 and not exists (select 1 from av19 where body is null) then perform cron.unschedule('av19_tick'); end if;
  return c; end $$;


--
-- Name: av_all_build(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.av_all_build() RETURNS integer
    LANGUAGE plpgsql
    AS $$ declare n int; begin
truncate av_all;
insert into av_all select av_code, (e->>'effective_date')::date, (e->>'split_factor')::float8 from (
  select av_code, data from sp_full_q where status='ok' union all select av_code, data from pilot_q where status='ok' union all select av_code, data from av_split_q where status='ok') q,
  jsonb_array_elements(case when jsonb_typeof(data)='array' then data else '[]'::jsonb end) e
where (e->>'split_factor')::float8 > 0 on conflict do nothing;
get diagnostics n=row_count; return n; end $$;


--
-- Name: av_chk_tick(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.av_chk_tick() RETURNS void
    LANGUAGE plpgsql
    SET statement_timeout TO '0'
    AS $$
declare k text := (select value from runner_settings where key='av_key'); r record; j jsonb;
begin
 for r in select q.symbol_id, q.req, h.status_code, h.content from av_chk_q q join net._http_response h on h.id=q.req where not q.done loop
  if r.status_code=200 and r.content ~ '^\s*\{' then
   j := r.content::jsonb -> 'Time Series (Daily)';
   if j is not null then
    update ev_chk c set av_close=(j->c.date::text->>'4. close')::float8, av_pc=(j->c.pdate::text->>'4. close')::float8 where c.symbol_id=r.symbol_id;
   end if;
   update av_chk_q set status=200, done=true where symbol_id=r.symbol_id;
  elsif r.status_code=429 or r.status_code>=500 then
   update av_chk_q set req=null where symbol_id=r.symbol_id;
  else
   update av_chk_q set status=r.status_code, done=true where symbol_id=r.symbol_id;
  end if;
  delete from net._http_response where id=r.req;
 end loop;
 update av_chk_q set req = net.http_get('https://www.alphavantage.co/query?function=TIME_SERIES_DAILY&outputsize=full&symbol='||tk||'&apikey='||k)
  where symbol_id = (select symbol_id from av_chk_q where req is null limit 1);
 if not exists (select 1 from av_chk_q where not done) then perform cron.unschedule('av-chk'); end if;
end $$;


--
-- Name: av_cmp_send(integer, integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.av_cmp_send(a integer, b integer) RETURNS integer
    LANGUAGE plpgsql
    AS $$
declare r record; k text := (select value from runner_settings where key='alphavantage_api_key'); i bigint;
begin
  for r in select * from av_cmp where n between a and b order by n loop
    insert into av_raw(fn,symbol,quarter,rid) values ('NEWS_SENTIMENT', r.code, 'cmp'||r.n,
      net.http_get('https://www.alphavantage.co/query?function=NEWS_SENTIMENT&tickers='||r.code||'&time_from='||to_char(r.date-3,'YYYYMMDD')||'T0000&time_to='||to_char(r.date+3,'YYYYMMDD')||'T2359&limit=1000&apikey='||k)) returning id into i;
    update av_cmp set av_id=i where n=r.n;
  end loop; return b-a+1; end $$;


--
-- Name: av_daily_tick(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.av_daily_tick() RETURNS integer
    LANGUAGE plpgsql
    AS $$
declare k text; r record; n int := 0; js jsonb;
begin
  select value into k from runner_settings where key='av_key';
  for r in select q.av_code, q.symbol_id, h.content from av_daily_q q join net._http_response h on h.id=q.req where not q.done loop
    begin
      if r.content ilike '%burst%' or r.content ilike '%rate limit%' then update av_daily_q set req=null, status='rate' where av_code=r.av_code;
      elsif r.content like '%Time Series (Daily)%' then
        js := (r.content::jsonb)->'Time Series (Daily)';
        delete from daily_bars where symbol_id=r.symbol_id and date>='2000-01-01';
        insert into daily_bars(symbol_id,date,open,high,low,close,adj_close,volume,split_factor,adj_factor,vol_factor)
          select r.symbol_id, e.key::date, (e.value->>'1. open')::float8, (e.value->>'2. high')::float8, (e.value->>'3. low')::float8, (e.value->>'4. close')::float8,
                 (e.value->>'5. adjusted close')::float8, (e.value->>'6. volume')::bigint, 1, 1, 1
          from jsonb_each(js) e where e.key::date>='2000-01-01';
        delete from corp_splits where symbol_id=r.symbol_id and kind='split';
        insert into corp_splits(symbol_id,date,ratio,factor,kind,in_price,vol_raw)
          select r.symbol_id, e.key::date, 'av:'||(e.value->>'8. split coefficient'), (e.value->>'8. split coefficient')::float8, 'split', true, false
          from jsonb_each(js) e where (e.value->>'8. split coefficient')::float8 <> 1 and e.key::date>='2000-01-01';
        delete from corp_divs where symbol_id=r.symbol_id and date>='2000-01-01';
        insert into corp_divs(symbol_id,date,value,ignored)
          select r.symbol_id, e.key::date, (e.value->>'7. dividend amount')::float8, false
          from jsonb_each(js) e where (e.value->>'7. dividend amount')::float8 > 0 and e.key::date>='2000-01-01';
        perform adj_compute(r.symbol_id);
        update symbols set extra=coalesce(extra,'{}'::jsonb)||'{"fiyat_kaynak":"alphavantage"}'::jsonb where id=r.symbol_id;
        update av_daily_q set done=true, status='ok' where av_code=r.av_code;
      else update av_daily_q set done=true, status=left(r.content,120) where av_code=r.av_code; end if;
    exception when others then update av_daily_q set done=true, status='hata '||left(sqlerrm,100) where av_code=r.av_code; end;
  end loop;
  for r in select av_code from av_daily_q where not done and req is null limit 1 loop
    update av_daily_q set req=net.http_get('https://www.alphavantage.co/query?function=TIME_SERIES_DAILY_ADJUSTED&outputsize=full&symbol='||r.av_code||'&apikey='||k) where av_code=r.av_code; n:=n+1;
  end loop;
  if not exists (select 1 from av_daily_q where not done) then perform cron.unschedule('av-daily'); end if;
  return n;
end $$;


--
-- Name: av_eps_tick(integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.av_eps_tick(batch integer DEFAULT 1) RETURNS text
    LANGUAGE plpgsql
    SET statement_timeout TO '0'
    AS $_$
declare r record; k text := (select value from runner_settings where key='av_key'); resp record; j jsonb; nn int; s int:=0;
begin
 for r in select * from av_eps_q where status='gonderildi' loop
  select status_code, content, timed_out, error_msg into resp from net._http_response where id=r.req;
  if not found then
    if r.sent_at < now()-interval '5 minutes' then update av_eps_q set status='bekliyor', req=null where symbol_id=r.symbol_id; end if;
    continue;
  end if;
  if resp.status_code=200 then
    begin j := resp.content::jsonb; exception when others then j := null; end;
    if j ? 'quarterlyEarnings' then
      insert into av_eps(symbol_id,period,report_date,report_time,eps_actual,eps_estimate)
      select r.symbol_id, (v->>'fiscalDateEnding')::date, nullif(v->>'reportedDate','')::date, nullif(v->>'reportTime',''),
        case when v->>'reportedEPS' ~ '^-?[0-9.]+$' then (v->>'reportedEPS')::float8 end,
        case when v->>'estimatedEPS' ~ '^-?[0-9.]+$' then (v->>'estimatedEPS')::float8 end
      from jsonb_array_elements(j->'quarterlyEarnings') v where v->>'fiscalDateEnding' ~ '^\d{4}-\d{2}-\d{2}$'
      on conflict do nothing;
      get diagnostics nn = row_count;
      update av_eps_q set status='tamam', n=nn where symbol_id=r.symbol_id;
    elsif j ? 'Information' or j ? 'Note' then
      update av_eps_q set status='bekliyor', req=null, err=left(resp.content,150) where symbol_id=r.symbol_id;
    else
      update av_eps_q set status='bos', n=0, err=left(resp.content,150) where symbol_id=r.symbol_id;
    end if;
  elsif resp.timed_out or resp.status_code>=500 or resp.status_code=429 then
    update av_eps_q set status='bekliyor', req=null where symbol_id=r.symbol_id;
  else
    update av_eps_q set status='hata', err=resp.status_code::text where symbol_id=r.symbol_id;
  end if;
 end loop;
 for r in select * from av_eps_q where status='bekliyor' order by grp, symbol_id limit batch loop
  update av_eps_q set status='gonderildi', sent_at=now(), req=net.http_get('https://www.alphavantage.co/query?function=EARNINGS&symbol='||replace(r.code,'-','.')||'&apikey='||k, timeout_milliseconds:=60000) where symbol_id=r.symbol_id;
  s:=s+1;
 end loop;
 return s::text;
end $_$;


--
-- Name: av_get(text, text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.av_get(p_label text, p_q text) RETURNS bigint
    LANGUAGE sql
    AS $$
insert into av_raw(fn,symbol,quarter,rid) values (split_part(p_q,'&',1), p_label, '', net.http_get('https://www.alphavantage.co/query?function='||p_q||'&apikey='||(select value from runner_settings where key='alphavantage_api_key'))) returning id $$;


--
-- Name: av_news_tick(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.av_news_tick() RETURNS integer
    LANGUAGE plpgsql
    AS $$
declare r record; k text := (select value from runner_settings where key='alphavantage_api_key'); c int := 0;
begin
  for r in select * from av_news where rid is null order by event_id limit 4 loop
    update av_news set sent_at=now(), rid=net.http_get('https://www.alphavantage.co/query?function=NEWS_SENTIMENT&tickers='||replace(r.code,'.','-')||'&time_from='||to_char(r.date-1,'YYYYMMDD')||'T0000&time_to='||to_char(r.date,'YYYYMMDD')||'T2359&limit=200&apikey='||k) where event_id=r.event_id;
    c := c+1;
  end loop;
  update av_news a set body=case when x.content ~ '^\s*[\{\[]' then x.content::jsonb else to_jsonb(x.content) end from net._http_response x where x.id=a.rid and a.body is null;
  if c=0 and not exists (select 1 from av_news where body is null) then perform cron.unschedule('av_news_tick'); end if;
  return c; end $$;


--
-- Name: av_probe_tick(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.av_probe_tick() RETURNS integer
    LANGUAGE plpgsql
    AS $$
declare r record;
begin
  for r in select permaticker, av_code from av_eps_probe where req is null order by permaticker limit 1 loop
    update av_eps_probe set req=net.http_get('https://www.alphavantage.co/query?function=EARNINGS&symbol='||r.av_code||'&apikey='||(select value from runner_settings where key='av_key'), timeout_milliseconds:=60000) where permaticker=r.permaticker;
  end loop;
  if not exists (select 1 from av_eps_probe where req is null) then perform cron.unschedule('av-probe'); end if;
  return 1;
end $$;


--
-- Name: av_split_tick(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.av_split_tick() RETURNS integer
    LANGUAGE plpgsql
    AS $$
declare k text; r record; n int := 0;
begin
  select value into k from runner_settings where key='av_key';
  for r in select q.av_code, h.content from av_split_q q join net._http_response h on h.id=q.req where not q.done loop
    begin
      if r.content ilike '%burst%' or r.content ilike '%rate limit%' then update av_split_q set req=null, status='rate' where av_code=r.av_code;
      elsif r.content like '%"data"%' then update av_split_q set done=true, status='ok', data=(r.content::jsonb)->'data' where av_code=r.av_code;
      else update av_split_q set done=true, status=left(r.content,120) where av_code=r.av_code; end if;
    exception when others then update av_split_q set done=true, status='parse '||left(sqlerrm,60) where av_code=r.av_code; end;
  end loop;
  for r in select av_code from av_split_q where not done and req is null limit 1 loop
    update av_split_q set req=net.http_get('https://www.alphavantage.co/query?function=SPLITS&symbol='||r.av_code||'&apikey='||k) where av_code=r.av_code; n:=n+1;
  end loop;
  if not exists (select 1 from av_split_q where not done) then perform cron.unschedule('av-split'); end if;
  return n;
end $$;


--
-- Name: av_tick(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.av_tick() RETURNS integer
    LANGUAGE plpgsql
    AS $$
declare k text; r record; n int := 0; c text;
begin
  select value into k from runner_settings where key='av_key';
  -- topla
  for r in select q.av_code, q.req, h.status_code, h.content from av_q q join net._http_response h on h.id=q.req where not q.done loop
    begin
      c := r.content;
      if c like '%Monthly Adjusted Time Series%' then
        update av_q set done=true, status='ok', data=(c::jsonb)->'Monthly Adjusted Time Series' where av_code=r.av_code;
      elsif c ilike '%rate limit%' or c ilike '%frequency%' or c ilike '%burst%' then
        update av_q set req=null, status='rate' where av_code=r.av_code;
      else
        update av_q set done=true, status=left(coalesce(c,'bos'),120) where av_code=r.av_code;
      end if;
    exception when others then update av_q set done=true, status='parse: '||left(sqlerrm,80) where av_code=r.av_code; end;
  end loop;
  -- gönder (en fazla 60 açık istek)
  for r in select av_code from av_q where not done and req is null limit greatest(0, least(1, 20 - (select count(*) from av_q where not done and req is not null))) loop
    update av_q set req = net.http_get('https://www.alphavantage.co/query?function=TIME_SERIES_MONTHLY_ADJUSTED&symbol='||r.av_code||'&apikey='||k) where av_code=r.av_code;
    n := n+1;
  end loop;
  if not exists (select 1 from av_q where not done) then perform cron.unschedule('av-q'); end if;
  return n;
end $$;


--
-- Name: av_tr_tick(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.av_tr_tick() RETURNS integer
    LANGUAGE plpgsql
    AS $$
declare r record; k text := (select value from runner_settings where key='alphavantage_api_key'); c int := 0;
begin
  update av_tr a set body=case when x.content ~ '^\s*[\{\[]' then x.content::jsonb else to_jsonb(x.content) end from net._http_response x where x.id=a.rid and a.body is null;
  -- hız sınırına takılanları yeniden sıraya al
  update av_tr set rid=null, body=null where body ? 'Information' and body->>'Information' ilike '%request%';
  for r in select * from av_tr where rid is null order by symbol, quarter limit 4 loop
    update av_tr set sent_at=now(), rid=net.http_get('https://www.alphavantage.co/query?function='||case when r.quarter='EARNINGS' then 'EARNINGS&symbol='||r.symbol else 'EARNINGS_CALL_TRANSCRIPT&symbol='||r.symbol||'&quarter='||r.quarter end||'&apikey='||k) where symbol=r.symbol and quarter=r.quarter;
    c := c+1;
  end loop;
  if c=0 and not exists (select 1 from av_tr where body is null) then perform cron.unschedule('av_tr_tick'); end if;
  return c; end $$;


--
-- Name: base_ev_build(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.base_ev_build() RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
-- Faz I tabanı motoru (base_series 20 hafta, 6 × ATR, 2 test) ile tüm S&P hisselerinin tabanları: rastgele örnek ve test için
declare s record; a jsonb; n int; k int; st int; rec jsonb;
begin
  for s in select distinct symbol_id id from sp500_periods where symbol_id is not null and symbol_id not in (select distinct symbol_id from base_ev) loop
    a := base_series(s.id, 20, 6, 2); n := coalesce(jsonb_array_length(a), 0);
    insert into base_ev(symbol_id) values (s.id);
    st := null;
    for k in 0 .. n - 1 loop
      rec := a->k;
      if rec->>7 = 'start' then st := k; insert into base_ev values (s.id, (rec->>0)::date, null, null, (rec->>9)::float8, rec->>12); end if;
      if rec->>7 in ('up','down') and st is not null then
        update base_ev set end_d = (rec->>0)::date, dir = rec->>7 where symbol_id = s.id and start_d = (a->st->>0)::date; st := null;
      end if;
    end loop;
  end loop;
  insert into runner_settings(key,value) values ('baseev_done', now()::text) on conflict (key) do update set value = excluded.value;
end $$;


--
-- Name: base_label_feat_build(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.base_label_feat_build() RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare s record; p jsonb; b jsonb;
begin
 delete from base_label_feat;
 for s in select * from base_label_sample loop
  p := phase_series(s.symbol_id,2,2); b := base_series(s.symbol_id,20,6,2,3);
  insert into base_label_feat values (s.ord,
   (select (x->>6)::float8 from jsonb_array_elements(p) x where (x->>0)::date < s.end_d order by (x->>0)::date desc limit 1),
   (select (x->>6)::float8 from jsonb_array_elements(p) x where (x->>0)::date < s.end_d - 56 order by (x->>0)::date desc limit 1),
   (select (x->>6)::float8 from jsonb_array_elements(p) x where (x->>0)::date <= s.start_d order by (x->>0)::date desc limit 1),
   (select (x->>11)::float8 from jsonb_array_elements(b) x where (x->>0)::date = s.start_d),
   (s.end_d - s.start_d)/7,
   (select (x->>5)::float8/(x->>6)::float8 - 1 from jsonb_array_elements(b) x where (x->>0)::date = s.start_d));
 end loop;
end $$;


--
-- Name: base_label_list(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.base_label_list() RETURNS jsonb
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
 select coalesce(jsonb_agg(jsonb_build_object('ord',s.ord,'symbol_id',s.symbol_id,'code',y.code,'start',s.start_d,'end',s.end_d,'label',s.label) order by s.ord),'[]'::jsonb) from base_label_sample s join symbols y on y.id=s.symbol_id $$;


--
-- Name: base_label_set(integer, text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.base_label_set(p_ord integer, p_label text) RETURNS void
    LANGUAGE sql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
 update base_label_sample set label = p_label, labeled_at = now() where ord = p_ord and p_label in ('evet','hayir','emin_degil') $$;


--
-- Name: base_list(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.base_list() RETURNS jsonb
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
 -- Faz I tabanları (başlangıcı S&P üyeliği içinde), yeniden eskiye; Efe'nin işaretiyle
 select coalesce(jsonb_agg(jsonb_build_object('symbol_id',e.symbol_id,'code',y.code,'start',e.start_d,'end',e.end_d,'a',e.kat,'dir',e.dir,'label',l.label,'note',l.note) order by e.start_d desc),'[]'::jsonb)
 from base_ev e join symbols y on y.id=e.symbol_id left join catalog_label l on l.code='AR_FAZ1' and l.symbol_id=e.symbol_id and l.start_d=e.start_d
 where exists (select 1 from sp500_periods p where p.symbol_id=e.symbol_id and e.start_d between p.date_from and coalesce(p.date_to,'2099-01-01')) $$;


--
-- Name: base_random_event(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.base_random_event() RETURNS jsonb
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
-- Faz I tabanlarından rastgele biri (S&P üyeliği içinde başlayan)
  select jsonb_build_object('symbol_id', e.symbol_id, 'start', e.start_d) from base_ev e where e.start_d is not null
   and exists (select 1 from sp500_periods p where p.symbol_id=e.symbol_id and e.start_d between p.date_from and coalesce(p.date_to,'2099-01-01')) order by random() limit 1
$$;


--
-- Name: base_series(bigint, integer, double precision, integer, double precision); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.base_series(p_symbol bigint, p_minw integer DEFAULT 20, p_mult double precision DEFAULT 6, p_tests integer DEFAULT 2, p_drop double precision DEFAULT 3) RETURNS jsonb
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
-- Faz I tabanı motoru (Katalog), haftalık düzeltilmiş fiyat (faz motorunun haftalık barları).
--  Pencere: son p_minw hafta (en az 4). Tavan = en yüksek, taban = en düşük haftalık kapanış.
--  Dar: tavan / taban − 1 ≤ p_mult × haftalık ATR% (pencerenin ortalama gerçek aralığı / önceki kapanış).
--  Test: hafta yükseği tavana yarım ATR yaklaşırsa tavan testi, hafta düşüğü tabana yarım ATR yaklaşırsa taban testi; sırayla, en az p_tests'er.
--  Düşüşten sonra: pencereden önceki haftanın fazı IV veya I VE pencereden önceki 52 haftanın en yüksek kapanışından tabana düşüş ln(zirve / taban) ≥ p_drop × haftalık ATR% (Efe 2026-11-05).
--  Kırılım: haftalık kapanış tavanın 1 ATR üstüne ya da tabanın 1 ATR altına çıkınca. Yeni taban, penceresi son kırılımdan sonra başlıyorsa aranır.
-- Çıktı satırı (cons_series ile aynı biçim): [hafta, açılış, yüksek, düşük, kapanış, tavan, taban, olay, taban no, bant/ATR katı, test, düşüş (ATR katı), önceki faz]
declare pw jsonb; n int; i int; j int; L int := greatest(p_minw, 4);
  d date[]; o float8[]; hh float8[]; ll float8[]; c float8[]; ph text[]; tr float8[];
  rh float8[]; rl float8[]; ev text[]; bx int[]; km float8[]; tc text[]; fz text[]; tt text[]; dk float8[];
  mx float8; mn float8; atr float8; act bool := false; ub float8; lb float8; kk float8; batr float8; fzv text; pk float8; dkv float8;
  lastb int := 0; nb int := 0; nt int; nbt int; side text; res jsonb;
begin
  pw := phase_series(p_symbol, 2, 2);
  select array_agg((t.e->>0)::date order by t.ord), array_agg((t.e->>1)::float8 order by t.ord), array_agg((t.e->>2)::float8 order by t.ord),
         array_agg((t.e->>3)::float8 order by t.ord), array_agg((t.e->>4)::float8 order by t.ord), array_agg(t.e->>7 order by t.ord)
    into d, o, hh, ll, c, ph from jsonb_array_elements(pw) with ordinality t(e, ord);
  n := coalesce(array_length(d,1),0);
  if n = 0 then return '[]'::jsonb; end if;
  tr := array_fill(null::float8, array[n]);
  for i in 2 .. n loop tr[i] := (greatest(hh[i], c[i-1]) - least(ll[i], c[i-1])) / c[i-1]; end loop;
  rh := array_fill(null::float8, array[n]); rl := rh; km := rh; dk := rh; ev := array_fill(null::text, array[n]); tc := ev; fz := ev; bx := array_fill(null::int, array[n]);
  i := L + 1;
  while i <= n loop
    if not act then
      if i - L + 1 > greatest(lastb, 1) and ph[i - L] in ('IV', 'I') then
        mx := c[i]; mn := c[i]; atr := 0;
        for j in i - L + 1 .. i loop if c[j] > mx then mx := c[j]; end if; if c[j] < mn then mn := c[j]; end if; atr := atr + coalesce(tr[j], 0); end loop;
        atr := atr / L;
        pk := null; for j in greatest(1, i - L - 51) .. i - L loop if pk is null or c[j] > pk then pk := c[j]; end if; end loop;
        dkv := case when atr > 0 and pk > 0 and mn > 0 then ln(greatest(pk, mn) / mn) / atr end;
        if atr > 0 and mx / mn - 1 <= p_mult * atr and dkv >= p_drop then
          nt := 0; nbt := 0; side := null; tt := array_fill(null::text, array[L]);
          for j in i - L + 1 .. i loop
            if hh[j] >= mx * (1 - 0.5 * atr) and side is distinct from 'T' then nt := nt + 1; side := 'T'; tt[j - i + L] := 'T';
            elsif ll[j] <= mn * (1 + 0.5 * atr) and side is distinct from 'B' then nbt := nbt + 1; side := 'B'; tt[j - i + L] := 'B'; end if;
          end loop;
          if nt >= p_tests and nbt >= p_tests then
            act := true; ub := mx; lb := mn; nb := nb + 1; kk := (mx / mn - 1) / atr; batr := atr; fzv := ph[i - L];
            for j in i - L + 1 .. i loop rh[j] := ub; rl[j] := lb; bx[j] := nb; km[j] := kk; fz[j] := fzv; dk[j] := dkv; tc[j] := tt[j - i + L]; end loop;
            ev[i - L + 1] := 'start';
          end if;
        end if;
      end if;
    else
      if c[i] > ub * (1 + batr) then ev[i] := 'up'; act := false; lastb := i;
      elsif c[i] < lb * (1 - batr) then ev[i] := 'down'; act := false; lastb := i;
      else rh[i] := ub; rl[i] := lb; bx[i] := nb; km[i] := kk; fz[i] := fzv; dk[i] := dkv; end if;
    end if;
    i := i + 1;
  end loop;
  select jsonb_agg(jsonb_build_array(d[x], round(o[x]::numeric,4), round(hh[x]::numeric,4), round(ll[x]::numeric,4), round(c[x]::numeric,4),
     round(rh[x]::numeric,4), round(rl[x]::numeric,4), ev[x], bx[x], round(km[x]::numeric,2), tc[x], round(dk[x]::numeric,1), fz[x]) order by x) into res from generate_series(1,n) x;
  return res;
end $$;


--
-- Name: bb_build(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.bb_build() RETURNS integer
    LANGUAGE plpgsql
    SET statement_timeout TO '0'
    AS $$
declare r record;
begin
 for r in select me from bb_me order by me loop
   insert into bb_mem select r.me, permaticker from sh_sp_members(r.me) on conflict do nothing;
 end loop;
 insert into bb_px
 select s.permaticker, date_trunc('month', s.date)::date, (array_agg(s.closeadj order by s.date desc))[1]
 from sh_sep s where s.permaticker in (select distinct permaticker from bb_mem) and s.date>='1998-01-01'
 group by 1,2 on conflict do nothing;
 insert into runner_settings(key,value) values ('bb_build_done', now()::text) on conflict (key) do update set value=excluded.value;
 return 1;
end $$;


--
-- Name: bb_sig_build(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.bb_sig_build() RETURNS integer
    LANGUAGE plpgsql
    SET statement_timeout TO '0'
    AS $$
begin
 delete from bb_sig where true;
 insert into bb_sig
 select m.me, m.permaticker, c.cd, c.s, p.s, c.s/nullif(p.s,0)-1,
   (select bool_or(abs(q.s/nullif(lag_s,0)-1) > 0.5) from (
      select qq.s, lag(qq.s) over (order by qq.cd) lag_s from (
        select distinct on (f.calendardate) f.calendardate cd, f.sharesbas s from sh_fund f
        where f.permaticker=m.permaticker and f.date<=m.me and f.calendardate between (c.cd - interval '1 year')::date and c.cd
        order by f.calendardate, f.date desc) qq) q)
 from bb_mem m
 cross join lateral (select f.calendardate cd, f.sharesbas s from sh_fund f where f.permaticker=m.permaticker and f.date<=m.me
                     order by f.calendardate desc, f.date desc limit 1) c
 left join lateral (select f.sharesbas s from sh_fund f where f.permaticker=m.permaticker and f.date<=m.me
                    and f.calendardate=(c.cd - interval '1 year')::date order by f.date desc limit 1) p on true
 where m.me between '1998-12-01' and '2026-09-30' and c.cd >= (m.me - interval '6 months')::date;
 insert into runner_settings(key,value) values ('bb_sig_done', now()::text) on conflict (key) do update set value=excluded.value;
 return 1;
end $$;


--
-- Name: bist_fund_adim(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.bist_fund_adim() RETURNS jsonb
    LANGUAGE plpgsql
    AS $$
-- Kart tradelab#57: BIST EODHD fundamentals (Earnings::History, outstandingShares). Geçici iş.
declare k text; r record; n_ok int:=0;
begin
  for r in select b.symbol_id, h.status_code, h.content, h.error_msg, h.timed_out from bist_fund b
           join net._http_response h on h.id=b.req_id and h.created >= b.fired_at - interval '2 minutes' where b.durum='gonderildi' loop
    if r.status_code=200 and r.content ~ '^\s*\{' then
      update bist_fund set fund=r.content::jsonb, durum='bitti', alindi=now() where symbol_id=r.symbol_id; n_ok:=n_ok+1;
    else
      update bist_fund set durum = case when r.status_code in (429,500,502,503,504) or r.timed_out then 'tekrar' else 'hata' end,
        hata = coalesce(r.status_code::text,'')||' '||left(coalesce(r.error_msg, r.content,''),120) where symbol_id=r.symbol_id;
    end if;
  end loop;
  update bist_fund set durum='tekrar' where durum='gonderildi' and fired_at < now()-interval '30 minutes';
  select value into k from runner_settings where key='eodhd_api_key';
  for r in select symbol_id, ticker from bist_fund where durum in ('bekliyor','tekrar') order by symbol_id limit 150 loop
    update bist_fund set req_id = net.http_get('https://eodhd.com/api/fundamentals/'||r.ticker
      ||'?filter=General::Code,General::ISIN,General::IsDelisted,Earnings::History,outstandingShares,SharesStats&fmt=json&api_token='||k, timeout_milliseconds=>60000),
      fired_at=now(), durum='gonderildi' where symbol_id=r.symbol_id;
  end loop;
  if not exists (select 1 from bist_fund where durum in ('bekliyor','tekrar','gonderildi')) then perform cron.unschedule('bist-fund'); end if;
  return jsonb_build_object('ok',n_ok);
end $$;


--
-- Name: bist_mali_collect(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.bist_mali_collect() RETURNS jsonb
    LANGUAGE plpgsql
    AS $$
declare r record;
begin
  for r in select b.symbol_id, h.status_code, h.content, h.error_msg, h.timed_out from bist_mali_ham b
           join net._http_response h on h.id=b.req_id and h.created >= b.fired_at - interval '2 minutes' where b.durum='gonderildi' loop
    begin
      if r.status_code=200 and r.content ~ '^\s*[\{\[]' then
        update bist_mali_ham set ham=r.content::jsonb, durum='bitti', alindi=now() where symbol_id=r.symbol_id;
      else
        update bist_mali_ham set durum = case when r.status_code in (429,500,502,503,504) or r.timed_out then 'tekrar' else 'hata' end,
          hata = coalesce(r.status_code::text,'')||' '||left(coalesce(r.error_msg, r.content,''),120) where symbol_id=r.symbol_id;
      end if;
    exception when others then update bist_mali_ham set durum='hata', hata=left(sqlerrm,150) where symbol_id=r.symbol_id;
    end;
  end loop;
  update bist_mali_ham set durum='tekrar' where durum='gonderildi' and fired_at < now()-interval '30 minutes';
  return (select jsonb_object_agg(durum, c) from (select durum, count(*) c from bist_mali_ham group by 1) z);
end $$;


--
-- Name: bist_mali_duz(bigint); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.bist_mali_duz(p_symbol bigint) RETURNS integer
    LANGUAGE plpgsql
    AS $_$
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
end $_$;


--
-- Name: bist_mali_duz_hepsi(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.bist_mali_duz_hepsi() RETURNS integer
    LANGUAGE plpgsql
    AS $$
declare r record; n int := 0;
begin
  for r in select symbol_id from bist_mali_ham where durum='bitti' loop n := n + bist_mali_duz(r.symbol_id); end loop;
  update bist_mali x set para_karisik = k.karisik from (
    select symbol_id, count(distinct para_birimi) filter (where para_birimi is distinct from 'TRL') > 1 karisik from bist_mali group by 1) k
  where k.symbol_id=x.symbol_id;
  return n;
end $$;


--
-- Name: bist_mali_fire(integer, text[]); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.bist_mali_fire(p_n integer DEFAULT 100, p_tickers text[] DEFAULT NULL::text[]) RETURNS integer
    LANGUAGE plpgsql
    AS $$
declare k text; r record; n int := 0;
begin
  select value into k from runner_settings where key='eodhd_api_key';
  for r in select symbol_id, ticker from bist_mali_ham where durum in ('bekliyor','tekrar') and (p_tickers is null or ticker = any(p_tickers)) order by symbol_id limit p_n loop
    update bist_mali_ham set req_id = net.http_get('https://eodhd.com/api/fundamentals/'||r.ticker
      ||'?filter=Financials::Balance_Sheet,Financials::Income_Statement,Financials::Cash_Flow&fmt=json&api_token='||k, timeout_milliseconds=>90000),
      fired_at=now(), durum='gonderildi', hata=null where symbol_id=r.symbol_id;
    n := n + 1;
  end loop;
  return n;
end $$;


--
-- Name: bt_av_bam(text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.bt_av_bam(t text) RETURNS text
    LANGUAGE sql IMMUTABLE
    AS $$ select case when t ilike 'pre%' then 'BeforeMarket' when t ilike 'post%' then 'AfterMarket' end $$;


--
-- Name: bt_av_collect(integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.bt_av_collect(p_ceyrek integer DEFAULT 2) RETURNS jsonb
    LANGUAGE plpgsql
    AS $_$
-- Dönem eşleme: aynı kodda ±20 gün içinde satır varsa o satır güncellenir (EODHD/AV dönem sonu farkı çift satır üretmesin).
-- Takvim: yalnız sonucu yazılmamış (actual boş) satırlar güncellenir. Sonuç: son p_ceyrek çeyrek yazılır.
declare r record; j jsonb; v_n int; v_tak int := 0; v_son int := 0; v_tek int := 0;
begin
  for r in select i.*, h.status_code st, h.content c, h.error_msg em from public.bilanco_takvim_av_istek i
           join net._http_response h on h.id=i.req and h.created >= i.at - interval '2 minutes' where i.durum='gonderildi' loop
    begin
      if r.st is distinct from 200 then raise exception 'HTTP %', r.st; end if;
      if r.tur='takvim' then
        if r.c not like 'symbol,name,reportDate%' then raise exception '%', left(r.c,120); end if;
        with c as (select split_part(l,',',1) sym, nullif(split_part(l,',',-5),'')::date rd, nullif(split_part(l,',',-4),'')::date fde,
                          nullif(split_part(l,',',-3),'')::numeric est, nullif(split_part(l,',',-2),'') cur, nullif(replace(split_part(l,',',-1),E'\r',''),'') tod
                   from regexp_split_to_table(r.c, E'\n') l where l !~ '^symbol,' and length(l) > 5),
        m as (select distinct on (k.kod, c.fde) k.kod, k.permaticker, c.* from c join public.bt_kod() k on k.kod = replace(c.sym,'.','-')||'.US' and k.son is null
              where c.rd is not null and c.fde is not null order by k.kod, c.fde, c.rd),
        t as (select m.*, coalesce((select b.donem from public.bilanco_takvim b where b.kod=m.kod and abs(b.donem-m.fde)<=45 order by abs(b.donem-m.fde) limit 1), m.fde) donem from m),
        up as (insert into public.bilanco_takvim as b(kod,donem,permaticker,report_date,before_after_market,currency,estimate,kaynak)
               select distinct on (kod,donem) kod,donem,permaticker,rd,public.bt_av_bam(tod),cur,est,'AV' from t order by kod,donem,rd
               on conflict (kod,donem) do update set report_date=excluded.report_date,
                  before_after_market=coalesce(excluded.before_after_market,b.before_after_market), estimate=coalesce(excluded.estimate,b.estimate),
                  kaynak='AV', guncellendi=now()
               where b.actual is null and (b.report_date, coalesce(b.estimate,-99999), coalesce(b.before_after_market,'')) is distinct from
                     (excluded.report_date, coalesce(excluded.estimate,b.estimate,-99999), coalesce(excluded.before_after_market,b.before_after_market,''))
               returning 1)
        select count(*) into v_n from up;
        v_tak := v_tak + v_n;
      else
        j := r.c::jsonb;
        if j ? 'Information' or j ? 'Note' then
          update public.bilanco_takvim_av_istek set durum=case when r.deneme>=4 then 'hata' else 'bekliyor' end, hata=left(coalesce(j->>'Information',j->>'Note'),120) where id=r.id;
          v_tek := v_tek+1; continue;
        end if;
        if jsonb_typeof(j->'quarterlyEarnings') is distinct from 'array' then raise exception 'çeyrek verisi yok: %', left(r.c,100); end if;
        with q as (select (e->>'fiscalDateEnding')::date fde, nullif(e->>'reportedDate','None')::date rd,
                          case when e->>'reportedEPS' ~ '^-?[0-9.]+$' then (e->>'reportedEPS')::numeric end act,
                          case when e->>'estimatedEPS' ~ '^-?[0-9.]+$' then (e->>'estimatedEPS')::numeric end est,
                          case when e->>'surprise' ~ '^-?[0-9.]+$' then (e->>'surprise')::numeric end dif,
                          case when e->>'surprisePercentage' ~ '^-?[0-9.]+$' then (e->>'surprisePercentage')::numeric end pct,
                          e->>'reportTime' tod
                   from jsonb_array_elements(j->'quarterlyEarnings') with ordinality t(e,o) where o <= p_ceyrek),
        t as (select q.*, coalesce((select b.donem from public.bilanco_takvim b where b.kod=r.kod and abs(b.donem-q.fde)<=45 order by abs(b.donem-q.fde) limit 1), q.fde) donem from q where q.rd is not null and q.act is not null),
        up as (insert into public.bilanco_takvim as b(kod,donem,permaticker,report_date,before_after_market,currency,actual,estimate,difference,percent,kaynak)
               select distinct on (donem) r.kod,donem,r.permaticker,rd,public.bt_av_bam(tod),'USD',act,est,dif,pct,'AV' from t order by donem, rd desc
               on conflict (kod,donem) do update set report_date=excluded.report_date, before_after_market=coalesce(excluded.before_after_market,b.before_after_market),
                  actual=excluded.actual, estimate=coalesce(excluded.estimate,b.estimate), difference=excluded.difference, percent=excluded.percent, kaynak='AV', guncellendi=now()
               where (b.report_date,b.actual,coalesce(b.estimate,-99999)) is distinct from (excluded.report_date,excluded.actual,coalesce(excluded.estimate,b.estimate,-99999))
               returning 1)
        select count(*) into v_n from up;
        v_son := v_son + v_n;
      end if;
      update public.bilanco_takvim_av_istek set durum='tamam', satir=v_n, hata=null where id=r.id;
    exception when others then
      update public.bilanco_takvim_av_istek set durum=case when r.deneme>=4 then 'hata' else 'bekliyor' end, hata=left(coalesce(r.em,sqlerrm),200) where id=r.id;
      v_tek := v_tek+1;
    end;
  end loop;
  return jsonb_build_object('takvim_satir',v_tak,'sonuc_satir',v_son,'tekrar',v_tek,'kalan',(select count(*) from public.bilanco_takvim_av_istek where durum in ('bekliyor','gonderildi')));
end $_$;


--
-- Name: bt_av_fire(integer, numeric); Type: PROCEDURE; Schema: public; Owner: -
--

CREATE PROCEDURE public.bt_av_fire(IN p_n integer DEFAULT 170, IN p_bekle numeric DEFAULT 0.55)
    LANGUAGE plpgsql
    AS $$
declare r record; v_key text; v_id bigint;
begin
  select value into v_key from public.runner_settings where key='av_key';
  for r in select id, tur, sym from public.bilanco_takvim_av_istek where durum='bekliyor' order by (tur='takvim') desc, id limit p_n loop
    v_id := net.http_get('https://www.alphavantage.co/query?function='||case when r.tur='takvim' then 'EARNINGS_CALENDAR&horizon=3month' else 'EARNINGS&symbol='||r.sym end||'&apikey='||v_key, timeout_milliseconds := 60000);
    update public.bilanco_takvim_av_istek set req=v_id, at=now(), durum='gonderildi', deneme=deneme+1 where id=r.id;
    commit;
    perform pg_sleep(p_bekle);
  end loop;
end $$;


--
-- Name: bt_av_gece(integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.bt_av_gece(p_max integer DEFAULT 300) RETURNS integer
    LANGUAGE plpgsql
    AS $$
-- Kuyruk: 1 takvim isteği + yakın zamanda bilançosu olup sonucu henüz yazılmamış hisseler (sonuç isteği).
declare v_n int;
begin
  insert into public.bilanco_takvim_av_istek(tur) values('takvim');
  insert into public.bilanco_takvim_av_istek(tur,kod,permaticker,sym)
  select 'sonuc', q.kod, q.permaticker, split_part(q.kod,'.US',1) from (
    select distinct on (b.kod) b.kod, b.permaticker, b.report_date from public.bilanco_takvim b
    where b.kod like '%.US' and b.actual is null and b.report_date between current_date - 30 and current_date
      and exists (select 1 from public.bt_kod() k where k.kod=b.kod and k.son is null)
    order by b.kod, b.report_date desc) q
  order by q.report_date desc limit p_max;
  get diagnostics v_n = row_count;
  return v_n + 1;
end $$;


--
-- Name: bt_collect(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.bt_collect() RETURNS integer
    LANGUAGE plpgsql
    AS $$
declare r record; v_n int := 0; v_satir int;
begin
  for r in
    select i.id, i.deneme, h.status_code, h.content, h.error_msg, h.timed_out
    from public.bilanco_takvim_istek i
    join net._http_response h on h.id = i.req and h.created >= i.at - interval '2 minutes'
    where i.durum = 'gonderildi'
  loop
    if r.status_code = 200 and jsonb_typeof(r.content::jsonb -> 'earnings') = 'array' then
      with x as (
        select e->>'code' kod, (e->>'date')::date donem, (e->>'report_date')::date rd, e->>'before_after_market' bam, e->>'currency' cur,
               (e->>'actual')::numeric act, (e->>'estimate')::numeric est, (e->>'difference')::numeric dif, (e->>'percent')::numeric pct
        from jsonb_array_elements(r.content::jsonb -> 'earnings') e
        where e->>'code' like '%.US' and e->>'date' is not null
      ), m as (
        select distinct on (x.kod, x.donem) x.*, k.permaticker
        from x join public.bt_kod() k on k.kod = x.kod and x.rd >= k.ilk and (k.son is null or x.rd <= k.son)
        order by x.kod, x.donem, x.rd desc
      ), up as (
        insert into public.bilanco_takvim as b (kod, donem, permaticker, report_date, before_after_market, currency, actual, estimate, difference, percent)
        select kod, donem, permaticker, rd, bam, cur, act, est, dif, pct from m
        on conflict (kod, donem) do update set permaticker = excluded.permaticker, report_date = excluded.report_date,
          before_after_market = excluded.before_after_market, currency = excluded.currency, actual = excluded.actual,
          estimate = excluded.estimate, difference = excluded.difference, percent = excluded.percent, guncellendi = now()
        where (b.permaticker, b.report_date, b.before_after_market, b.currency, b.actual, b.estimate, b.difference, b.percent)
          is distinct from (excluded.permaticker, excluded.report_date, excluded.before_after_market, excluded.currency, excluded.actual, excluded.estimate, excluded.difference, excluded.percent)
        returning 1
      )
      select count(*) into v_satir from up;
      update public.bilanco_takvim_istek set durum = 'tamam', satir = v_satir, hata = null where id = r.id;
    else
      update public.bilanco_takvim_istek
        set durum = case when r.deneme >= 4 then 'hata' else 'bekliyor' end,
            hata = coalesce(r.status_code::text, '') || ' ' || left(coalesce(r.error_msg, r.content, ''), 200)
      where id = r.id;
    end if;
    v_n := v_n + 1;
  end loop;
  return v_n;
end $$;


--
-- Name: bt_fire(integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.bt_fire(p_n integer DEFAULT 50) RETURNS integer
    LANGUAGE plpgsql
    AS $$
declare v_key text; v_n int := 0; r record; v_id bigint;
begin
  select value into v_key from public.runner_settings where key = 'eodhd_api_key';
  for r in select id, kodlar, bas, bit from public.bilanco_takvim_istek where durum = 'bekliyor' order by id limit p_n for update skip locked loop
    v_id := net.http_get('https://eodhd.com/api/calendar/earnings?api_token=' || v_key || '&fmt=json&from=' || r.bas || '&to=' || r.bit
            || coalesce('&symbols=' || r.kodlar, ''), timeout_milliseconds := 120000);
    update public.bilanco_takvim_istek set durum = 'gonderildi', req = v_id, at = now(), deneme = deneme + 1 where id = r.id;
    v_n := v_n + 1;
  end loop;
  return v_n;
end $$;


--
-- Name: bt_gece(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.bt_gece() RETURNS integer
    LANGUAGE plpgsql
    AS $$
begin
  insert into public.bilanco_takvim_istek (kodlar, bas, bit) values (null, current_date - 7, current_date + 14);
  return public.bt_fire(5);
end $$;


--
-- Name: bt_kod(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.bt_kod() RETURNS TABLE(permaticker bigint, kod text, ilk date, son date)
    LANGUAGE sql STABLE
    AS $_$
  select t.permaticker,
         replace(case when t.isdelisted then regexp_replace(t.ticker,'[0-9]+$','') else t.ticker end, '.', '-') || '.US',
         t.firstpricedate - 31,
         case when t.isdelisted then t.lastpricedate + 10 else null end
  from (select distinct u.permaticker from public.us_univ u where u.year >= 2014) p
  join public.sh_tickers2 t on t.permaticker = p.permaticker
  where t.lastpricedate is null or t.lastpricedate >= '2015-01-01'
$_$;


--
-- Name: cat_build_all(); Type: PROCEDURE; Schema: public; Owner: -
--

CREATE PROCEDURE public.cat_build_all()
    LANGUAGE plpgsql
    AS $$
declare r record; k int := 0;
begin
  set statement_timeout = 0;
  for r in select s.id, y.code='SPY' spy from (select distinct symbol_id id from sp500_periods union select id from symbols where code='SPY' and exchange='US') s join symbols y on y.id=s.id
           where not exists (select 1 from cat_build_done d where d.symbol_id=s.id) loop
    begin
      perform cat_build_sym(r.id, r.spy);
      insert into cat_build_done values (r.id, null) on conflict do nothing;
    exception when others then
      insert into cat_build_done values (r.id, sqlerrm) on conflict do nothing;
    end;
    k := k + 1; if k % 10 = 0 then commit; end if;
  end loop;
  insert into runner_settings(key,value) values ('catbuild_done', now()::text) on conflict (key) do update set value=excluded.value;
  perform cron.unschedule('catbuild3');
  commit;
end $$;


--
-- Name: cat_build_sym(bigint, boolean); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.cat_build_sym(p bigint, p_spy boolean DEFAULT false) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare v_ph jsonb; v_co jsonb; v_sh jsonb;
begin
  v_sh := sharp_series(p, 2);
  insert into cat_sharp_ev select p, (x->>0)::date, x->>8, (x->>7)::numeric from jsonb_array_elements(v_sh) x
   where x->>8 is not null and (p_spy or exists (select 1 from sp500_periods m where m.symbol_id=p and (x->>0)::date between m.date_from and coalesce(m.date_to,'2099-01-01')))
   on conflict do nothing;
  if p_spy then return; end if;
  v_ph := phase_series(p);
  insert into cat_phase_ev
  with r as (select (x->>0)::date t, x->>7 fz, row_number() over () i from jsonb_array_elements(v_ph) x),
  g as (select r.*, r.i - row_number() over (partition by r.fz order by r.i) grp from r where r.fz is not null),
  seg as (select g.fz, min(g.t) s, max(g.t) e, count(*) w, max(g.i) mi from g group by g.fz, g.grp)
  select p, seg.fz, seg.s, seg.e, seg.w, seg.mi = (select max(i) from r) from seg
   where exists (select 1 from sp500_periods m where m.symbol_id=p and seg.s between m.date_from and coalesce(m.date_to,'2099-01-01'))
  on conflict do nothing;
  v_co := cons_series(p, 60, 4, 2);
  insert into cat_cons_ev
  with r as (select (x->>0)::date t, x->>7 ev, (x->>8)::int box, row_number() over () i from jsonb_array_elements(v_co) x),
  b as (select r.box, min(r.t) s, max(r.t) e, count(*) n, max(r.i) mi from r where r.box is not null group by r.box)
  select p, b.s, b.e, nx.t, case when nx.ev in ('up','down') then nx.ev end, b.n from b left join r nx on nx.i=b.mi+1
   where exists (select 1 from sp500_periods m where m.symbol_id=p and b.s between m.date_from and coalesce(m.date_to,'2099-01-01'))
  on conflict do nothing;
end $$;


--
-- Name: catalog_bench_px(bigint, date); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.catalog_bench_px(bid bigint, d date) RETURNS double precision
    LANGUAGE sql STABLE
    AS $$
 select adj_close from daily_bars where symbol_id=bid and date<=d order by date desc limit 1 $$;


--
-- Name: catalog_fill_swing(integer, date, date); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.catalog_fill_swing(p_setup integer, p_from date, p_to date) RETURNS integer
    LANGUAGE plpgsql
    AS $$
declare f jsonb; bid bigint; n int;
begin
 select src_filter into f from catalog_setups where id=p_setup;
 select id into bid from symbols where (f->>'exchange'='US' and code='SPY' and exchange='US') or (f->>'exchange'='IS' and code='XU100' and exchange='INDX') limit 1;
 insert into catalog_events(setup_id, src_table, src_id, symbol_id, code, exchange, event_time, trigger_time, entry, stop, ret_5, ret_20, ret_60, bench_20, bench_60, range60, score_20, score_60, win, year, extra)
 select p_setup, 'swing_events', e.id, e.symbol_id, e.code, e.exchange, e.event_date::timestamptz, coalesce(e.trigger_date,e.event_date)::timestamptz,
   en.close, nullif(e.params->>'stop_price','')::float8,
   f5.a/en.adj-1, f20.a/en.adj-1, f60.a/en.adj-1,
   catalog_bench_px(bid,f20.d)/catalog_bench_px(bid,en.d)-1, catalog_bench_px(bid,f60.d)/catalog_bench_px(bid,en.d)-1,
   rg.r, null, null, null, extract(year from e.event_date)::int, e.params
 from swing_events e
 cross join lateral (select date d, adj_close adj, close from daily_bars b where b.symbol_id=e.symbol_id and b.date>=coalesce(e.trigger_date,e.event_date) order by date limit 1) en
 left join lateral (select date d, adj_close a from daily_bars b where b.symbol_id=e.symbol_id and b.date>en.d order by date offset 4 limit 1) f5 on true
 left join lateral (select date d, adj_close a from daily_bars b where b.symbol_id=e.symbol_id and b.date>en.d order by date offset 19 limit 1) f20 on true
 left join lateral (select date d, adj_close a from daily_bars b where b.symbol_id=e.symbol_id and b.date>en.d order by date offset 59 limit 1) f60 on true
 left join lateral (select avg((high-low)/nullif(close,0)) r from (select high, low, close from daily_bars b where b.symbol_id=e.symbol_id and b.date<e.event_date order by date desc limit 60) z) rg on true
 where e.setup=f->>'setup' and e.exchange=f->>'exchange' and e.event_date between p_from and p_to
 on conflict (setup_id, src_id) do nothing;
 get diagnostics n = row_count; return n;
end $$;


--
-- Name: catalog_filter_summary(integer, integer, text, jsonb); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.catalog_filter_summary(p_setup integer, p_year integer DEFAULT NULL::integer, p_label text DEFAULT NULL::text, p_f jsonb DEFAULT '{}'::jsonb) RETURNS jsonb
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
 select jsonb_build_object('n', count(*), 'gap', avg(coalesce(c.gap, (e.extra->>'_g')::float)), 'r20', avg(e.ret_20), 'r60', avg(e.ret_60),
   'med60', percentile_cont(0.5) within group (order by e.ret_60), 'win', avg((e.ret_60>0)::int))
 from catalog_events e left join pead_c c on e.src_table='pead_c' and c.id=e.src_id
 where e.setup_id=p_setup and (p_year is null or e.year=p_year) and (p_label is null or e.label=p_label)
   and not exists (select 1 from jsonb_each_text(coalesce(p_f,'{}'::jsonb)) f where e.extra->>f.key is distinct from f.value)
$$;


--
-- Name: catalog_label_put(text, bigint, date, text, text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.catalog_label_put(p_code text, p_symbol bigint, p_start date, p_label text, p_note text DEFAULT NULL::text) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
begin
  -- 2026-11-11: tek işaret 'gecersiz' + not; p_label null = işareti kaldır. Eski 'dogru' satırları duruyor (arayüzde gösterilmez).
  if p_label is null then delete from catalog_label where code=p_code and symbol_id=p_symbol and start_d=p_start; return; end if;
  insert into catalog_label (code, symbol_id, start_d, label, note) values (p_code, p_symbol, p_start, p_label, nullif(trim(p_note),''))
  on conflict (code, symbol_id, start_d) do update set label = excluded.label, note = excluded.note, labeled_at = now();
end $$;


--
-- Name: catalog_refresh_cache(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.catalog_refresh_cache() RETURNS integer
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare n int; begin
 insert into catalog_cache(setup_id, stats, summary, refreshed_at)
 select s.id, catalog_setup_stats_calc(s.id), to_jsonb(v), now() from catalog_setups s join catalog_setup_summary_calc v on v.id=s.id
 on conflict (setup_id) do update set stats=excluded.stats, summary=excluded.summary, refreshed_at=now();
 get diagnostics n = row_count; return n; end $$;


--
-- Name: catalog_setup_stats(integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.catalog_setup_stats(p_setup integer) RETURNS jsonb
    LANGUAGE sql STABLE
    AS $$ select stats from catalog_cache where setup_id=p_setup $$;


--
-- Name: catalog_setup_stats_calc(integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.catalog_setup_stats_calc(p_setup integer) RETURNS jsonb
    LANGUAGE sql STABLE
    AS $$
with e as (select *, ret_pct x from catalog_events where setup_id=p_setup and ret_pct is not null),
agg as (select k, grp, count(*) n, avg((x>0)::int) win, percentile_cont(0.5) within group (order by x) med,
   avg(x) filter (where x>0) avg_win, avg(x) filter (where x<=0) avg_loss,
   sum(x) filter (where x>0) / nullif(abs(sum(x) filter (where x<0)),0) profit_factor, avg(x) expectancy
 from (select 'genel' k, 'Tümü' grp, * from e union all select 'yil', year::text, * from e union all select 'buyukluk', coalesce(size_bucket,'Bilinmiyor'), * from e union all select 'yon', side, * from e) z group by k, grp)
select jsonb_build_object('genel', (select jsonb_agg(to_jsonb(a)) from agg a where k='genel'),
 'yil', (select jsonb_agg(to_jsonb(a) order by grp) from agg a where k='yil'),
 'buyukluk', (select jsonb_agg(to_jsonb(a) order by grp) from agg a where k='buyukluk'),
 'yon', (select jsonb_agg(to_jsonb(a) order by grp) from agg a where k='yon')) $$;


--
-- Name: catalog_sh_bars(bigint, date); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.catalog_sh_bars(p_perma bigint, p_day date) RETURNS jsonb
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
select jsonb_build_object(
 'before', coalesce((select jsonb_agg(to_jsonb(b) order by b.date desc) from (select date, open, high, low, close, closeadj adj_close, volume from sh_sep where permaticker=p_perma and date<p_day order by date desc limit 320) b),'[]'),
 'after', coalesce((select jsonb_agg(to_jsonb(a) order by a.date) from (select date, open, high, low, close, closeadj adj_close, volume from sh_sep where permaticker=p_perma and date>=p_day order by date limit 81) a),'[]')) $$;


--
-- Name: catalog_ticker_n(text, jsonb); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.catalog_ticker_n(p_source text, p_filter jsonb DEFAULT NULL::jsonb) RETURNS integer
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
select case
  when p_source = 'sharp_series' and p_filter->>'only' = 'spy' then
    (select count(*)::int from symbols s where s.code = 'SPY' and s.exchange = 'US' and exists (select 1 from daily_bars b where b.symbol_id = s.id))
  when p_source = 'news19_series' then (select count(distinct symbol_id)::int from news_events where ntype_final is not null and date between '2019-01-01' and '2019-12-31')
  when p_source = 'prod_series' then (select count(distinct symbol_id)::int from av19_cand where keep)
  when p_source = 'gap_series' then (select count(distinct symbol_id)::int from gap_reason)
  when p_source in ('phase_series','cons_series','base_series','sharp_series','atrx_series','cuph_series') then
    (select count(distinct p.symbol_id)::int from sp500_periods p join symbol_stats t on t.symbol_id = p.symbol_id where t.n_bars > 0)
  when p_source = 'intraday_events' then (select count(distinct symbol_id)::int from minute_bars)
  when p_source = 'catalog_events' then (select count(distinct coalesce(e.symbol_id::text, 'pk:'||(e.extra->>'_pk')))::int from catalog_events e join catalog_setups s on s.id = e.setup_id where s.source = 'catalog_events' and s.active and s.src_filter = p_filter)
  else 0 end $$;


--
-- Name: catalog_year_stats(integer, jsonb); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.catalog_year_stats(p_setup integer, p_f jsonb DEFAULT '{}'::jsonb) RETURNS jsonb
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
with e as (select year, ret_60 x, ret_60 - bench_60 ex from catalog_events e
  where setup_id=p_setup and ret_60 is not null
    and not exists (select 1 from jsonb_each_text(coalesce(p_f,'{}'::jsonb)) f where e.extra->>f.key is distinct from f.value)),
g as (select year::text grp, 0 o, * from e union all select 'Toplam', 1, * from e),
a as (select grp, o, count(*) n, avg((x>0)::int) win, avg(x) avg, percentile_cont(0.5) within group (order by x) med,
  avg(x) filter (where x>0) avg_win, avg(x) filter (where x<=0) avg_loss,
  sum(x) filter (where x>0)/nullif(abs(sum(x) filter (where x<0)),0) pf, avg(ex) ex
  from g group by grp, o)
select coalesce(jsonb_agg(to_jsonb(a) - 'o' order by o, grp), '[]') from a $$;


--
-- Name: chk_sh_jumps_build(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.chk_sh_jumps_build() RETURNS integer
    LANGUAGE plpgsql
    AS $$
begin
  drop table if exists chk_sh_jumps;
  create table chk_sh_jumps as
  with mem as (select permaticker, make_date(year,7,1) d0, coalesce(cikis, make_date(year+1,6,30)) d1, tier from us_univ),
  r as (select s.permaticker, s.date, s.closeadj/lag(s.closeadj) over w - 1 r, s.closeunadj/lag(s.closeunadj) over w - 1 ru
        from sh_sep s where s.permaticker in (select permaticker from us_univ) and s.closeadj>0 window w as (partition by s.permaticker order by s.date))
  select r.*, m.tier,
    exists (select 1 from sh_actions a join sh_tickers2 t on t.ticker=a.ticker where t.permaticker=r.permaticker and a.action='split' and a.date between r.date-7 and r.date+7) split_yakin
  from r join mem m on m.permaticker=r.permaticker and r.date between m.d0 and m.d1
  where abs(r.r) > 0.5;
  insert into runner_settings(key,value,updated_at) values ('chk_sh_jumps_done', now()::text, now()) on conflict (key) do update set value=excluded.value, updated_at=now();
  return 1;
end $$;


--
-- Name: chk_sh_old_build(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.chk_sh_old_build() RETURNS integer
    LANGUAGE plpgsql
    AS $$
begin
  drop table if exists chk_sh_map;
  create table chk_sh_map as
  with o as (select y.id symbol_id, m.cik from univ_map m join symbols y on y.code=m.code and y.exchange='US' and y.type='hisse'
             union select symbol_id, cik from sp_cik where cik is not null)
  select distinct o.symbol_id, u.permaticker from o join (select distinct permaticker, cik from us_univ) u on u.cik=o.cik;
  drop table if exists chk_sh_old;
  create table chk_sh_old as
  with mem as (select u.permaticker, make_date(u.year,7,1) d0, coalesce(u.cikis, make_date(u.year+1,6,30)) d1, u.tier from us_univ u where u.year>=2003),
  s as (select s.permaticker, s.date, s.closeadj/lag(s.closeadj) over (partition by s.permaticker order by s.date) - 1 rs
        from sh_sep s where s.permaticker in (select permaticker from chk_sh_map) and s.date>='2003-06-01' and s.closeadj>0),
  o as (select m.permaticker, b.date, (b.close*b.adj_factor)/lag(b.close*b.adj_factor) over (partition by b.symbol_id order by b.date) - 1 ro
        from daily_bars b join chk_sh_map m on m.symbol_id=b.symbol_id where b.date>='2003-06-01' and b.close>0 and b.adj_factor>0)
  select s.permaticker, s.date, mem.tier, s.rs, o.ro from s join o using (permaticker, date) join mem on mem.permaticker=s.permaticker and s.date between mem.d0 and mem.d1
  where abs(ln((1+s.rs)/(1+o.ro))) > 0.05;
  insert into runner_settings(key,value,updated_at) values ('chk_sh_old_done', now()::text, now()) on conflict (key) do update set value=excluded.value, updated_at=now();
  return 1;
end $$;


--
-- Name: cik_lu_tick(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.cik_lu_tick() RETURNS integer
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare n int;
begin
  -- SEC EDGAR isim araması ile CIK bulma (Efe, 2026-11-11): 5 sn'de 5 istek
  with r as (
    select c.symbol_id, c.q, h.value h, h.ord
    from cik_lu c join net._http_response x on x.id=c.rid and x.status_code=200
    cross join lateral jsonb_array_elements(x.content::jsonb->'hits'->'hits') with ordinality h(value, ord)
    where not c.done),
  best as (select distinct on (symbol_id) symbol_id, (h->>'_id')::bigint cik, h->'_source'->>'entity' entity,
      case when nm_norm(h->'_source'->>'entity') = nm_norm(q) then 'isim' else 'isim-başı' end how
    from r where nm_norm(h->'_source'->>'entity') = nm_norm(q)
       or (nm_norm(h->'_source'->>'entity') like nm_norm(q)||' %' and length(nm_norm(q)) >= 6)
    order by symbol_id, (nm_norm(h->'_source'->>'entity') = nm_norm(q)) desc, ord)
  update cik_lu c set cik=b.cik, entity=b.entity, how=b.how from best b where b.symbol_id=c.symbol_id;
  update cik_lu c set done=true from net._http_response x where x.id=c.rid and x.status_code in (200,404) and not c.done;
  update cik_lu q set rid = net.http_get('https://efts.sec.gov/LATEST/search-index?keysTyped='||replace(replace(q.q,'&','and'),' ','%20'),
     headers:='{"User-Agent":"<GIZLI>"}'::jsonb, timeout_milliseconds:=30000)
  where q.symbol_id in (select q2.symbol_id from cik_lu q2 left join net._http_response r on r.id=q2.rid
     where not q2.done and (q2.rid is null or r.status_code=429 or (r.id is null and q2.rid < (select coalesce(max(id),0)-50 from net._http_response))) limit 5);
  get diagnostics n = row_count;
  if n = 0 and not exists (select 1 from cik_lu where not done) then perform cron.unschedule('cik-lu'); end if;
  return n;
end $$;


--
-- Name: cons_base_build(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.cons_base_build() RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare e record; s bigint; c0 float8; r record; k int;
begin
  perform setseed(0.42);
  for e in select * from cons_e2 order by symbol_id, det_d loop
    c0 := null; k := 0;
    while c0 is null and k < 5 loop
      select p.symbol_id into s from sp500_periods p where e.det_d between p.date_from and coalesce(p.date_to,'2099-01-01') and p.symbol_id is not null and p.symbol_id <> e.symbol_id order by random() limit 1;
      select b.close*coalesce(b.adj_factor,1) into c0 from daily_bars b where b.symbol_id = s and b.date = e.det_d and b.close > 0;
      k := k + 1;
    end loop;
    if c0 is null then continue; end if;
    select b.date dt, case when b.close*coalesce(b.adj_factor,1) >= c0*e.top/e.c_det then 'up' else 'down' end d into r
      from daily_bars b where b.symbol_id = s and b.date > e.det_d and b.date <= e.det_d + 365
       and (b.close*coalesce(b.adj_factor,1) >= c0*e.top/e.c_det or b.close*coalesce(b.adj_factor,1) <= c0*e.bot/e.c_det) order by b.date limit 1;
    insert into cons_base values (e.symbol_id, e.det_d, e.per, e.res, s, c0, r.dt, r.d);
  end loop;
  insert into runner_settings(key,value) values ('consbase_done', now()::text) on conflict (key) do update set value = excluded.value;
end $$;


--
-- Name: cons_build(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.cons_build() RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
begin
  drop table if exists cons_d;
  create table cons_d as
  select b.symbol_id, row_number() over (partition by b.symbol_id order by b.date)::int i, b.date, b.close*coalesce(b.adj_factor,1) ac
  from daily_bars b where b.symbol_id in (select distinct symbol_id from sp500_periods where symbol_id is not null) and b.date >= '2002-06-01' and b.close > 0;
  alter table cons_d add column mx float8, add column mn float8, add column mem bool;
  update cons_d d set mx = w.mx, mn = w.mn from (select symbol_id, i, case when count(*) over k = 60 then max(ac) over k end mx, min(ac) over k mn from cons_d window k as (partition by symbol_id order by i rows between 59 preceding and current row)) w where w.symbol_id=d.symbol_id and w.i=d.i;
  update cons_d d set mem = exists (select 1 from sp500_periods p where p.symbol_id=d.symbol_id and d.date between p.date_from and coalesce(p.date_to,'2099-01-01'));
  create index on cons_d(symbol_id, i);
  analyze cons_d;
  insert into runner_settings(key,value) values ('cons_done', now()::text) on conflict (key) do update set value=excluded.value;
end $$;


--
-- Name: cons_fz_build(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.cons_fz_build() RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare s record; pw jsonb;
begin
  for s in select distinct symbol_id id from cons_e2 loop
    pw := phase_series(s.id, 2, 2);
    update cons_e2 e set fz = (select t.e->>7 from jsonb_array_elements(pw) t(e) where (t.e->>0)::date < date_trunc('week', e.start_d)::date order by (t.e->>0)::date desc limit 1)
      where e.symbol_id = s.id;
  end loop;
  insert into runner_settings(key,value) values ('consfz_done', now()::text) on conflict (key) do update set value = excluded.value;
end $$;


--
-- Name: cons_list(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.cons_list() RETURNS jsonb
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
 -- Katalog: yatay bantlar 60/4/2 (S&P), yalnız yukarı kırılanlar (Efe, 2026-11-11); kırılım günü RVOL (adet hacim / önceki 50 gün ortalaması)
 -- ve bilanço: sabah açıklaması kırılım günü ya da akşam açıklaması bir önceki işlem günü
 select coalesce(jsonb_agg(jsonb_build_object('symbol_id',e.symbol_id,'code',y.code,'start',e.start_d,'end',e.break_d,'a',e.days,
   'rvol', v.rvol, 'earn', er.j, 'label',l.label,'note',l.note) order by e.break_d desc),'[]'::jsonb)
 from cat_cons_ev e join symbols y on y.id=e.symbol_id
 left join catalog_label l on l.code='AR_KONS' and l.symbol_id=e.symbol_id and l.start_d=e.start_d
 left join lateral (
   select b.volume*coalesce(b.vol_factor,1) / nullif((select avg(p.volume*coalesce(p.vol_factor,1)) from (select volume, vol_factor from daily_bars p where p.symbol_id=e.symbol_id and p.date<e.break_d order by p.date desc limit 50) p),0) rvol
   from daily_bars b where b.symbol_id=e.symbol_id and b.date=e.break_d) v on true
 left join lateral (
   select jsonb_build_object('d',h.report_date,'t',h.timing,'act',h.eps_actual,'est',h.eps_estimate,'sur',h.surprise_pct) j
   from eps_hist h where h.symbol_id=e.symbol_id and (
     (h.report_date=e.break_d and coalesce(h.timing,'BeforeMarket')<>'AfterMarket')
     or (h.timing='AfterMarket' and h.report_date=(select max(p.date) from daily_bars p where p.symbol_id=e.symbol_id and p.date<e.break_d)))
   limit 1) er on true
 where e.dir='up' $$;


--
-- Name: cons_random_event(double precision); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.cons_random_event(p_dd double precision DEFAULT '-0.30'::numeric) RETURNS jsonb
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
-- Yatay bant testindeki (test 75/78) olaylardan rastgele bir Faz I bandı: bant başından önceki haftanın fazı IV veya I (düşüş sonrası)
  select jsonb_build_object('symbol_id', symbol_id, 'start', start_d, 'fz', fz) from cons_e2 where fz in ('IV','I') order by random() limit 1
$$;


--
-- Name: cons_series(bigint, integer, double precision, integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.cons_series(p_symbol bigint, p_len integer DEFAULT 60, p_mult double precision DEFAULT 5, p_tests integer DEFAULT 2) RETURNS jsonb
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
-- Yatay bant motoru (Katalog), günlük düzeltilmiş fiyat. Son p_len gün için:
--  Tavan = en yüksek kapanış, taban = en düşük kapanış.
--  Dar: tavan / taban − 1 ≤ p_mult × ATR% (aynı günlerin ortalama gerçek aralığı / önceki kapanış).
--  Test: gün yükseği tavana yarım ATR kadar yaklaşırsa tavan testi, gün düşüğü tabana yarım ATR yaklaşırsa taban testi.
--        Testler sırayla sayılır (tavan, taban, tavan…): aynı tarafa art arda gelen testler tek sayılır. En az p_tests tavan ve p_tests taban testi.
-- Şartlar sağlanınca bant o p_len günün başından işaretlenir; kapanış tavanın 1 ATR üstüne ya da tabanın 1 ATR altına çıkana kadar uzar (kırılım; Efe 2026-11-05). Yeni bant, penceresi son kırılımdan sonra başlıyorsa aranır.
-- Çıktı satırı: [tarih, açılış, yüksek, düşük, kapanış, tavan, taban, olay(null|'start'|'up'|'down'), bant no, bant/ATR katı, test(null|'T'|'B'), bant başında 1 yıllık zirveden uzaklık, bant başından önceki haftanın fazı]
declare d date[]; o float8[]; hh float8[]; ll float8[]; c float8[]; tr float8[]; n int; i int; j int;
  rh float8[]; rl float8[]; ev text[]; bx int[]; km float8[]; tc text[]; tt text[]; mx float8; mn float8; atr float8; act bool := false; ub float8; lb float8; kk float8;
  lastb int := 0; nb int := 0; nt int; nbt int; side text; res jsonb; dz float8[]; pk float8; ddv float8; batr float8; fz text[]; fzv text; pw jsonb; pwk date[]; pph text[];
begin
  select array_agg(date order by date), array_agg(coalesce(open,close)*coalesce(adj_factor,1) order by date), array_agg(high*coalesce(adj_factor,1) order by date),
         array_agg(low*coalesce(adj_factor,1) order by date), array_agg(close*coalesce(adj_factor,1) order by date)
    into d, o, hh, ll, c from daily_bars where symbol_id = p_symbol and close > 0 and date >= '2000-01-01';
  n := coalesce(array_length(d,1),0);
  if n = 0 then return '[]'::jsonb; end if;
  tr := array_fill(null::float8, array[n]);
  for i in 2 .. n loop tr[i] := (greatest(hh[i], c[i-1]) - least(ll[i], c[i-1])) / c[i-1]; end loop;
  rh := array_fill(null::float8, array[n]); rl := rh; km := rh; ev := array_fill(null::text, array[n]); tc := ev; bx := array_fill(null::int, array[n]); dz := rh; fz := ev;
  -- Haftalık faz (faz motoru: MA10 + MA30, 2 hafta teyit); bant başından önceki son tamamlanmış haftanın fazı
  pw := '[]'::jsonb; -- faz bilgisi bu motorda kullanılmıyor (Faz I ayrı motor: base_series)
  select array_agg((t.e->>0)::date order by t.ord), array_agg(t.e->>7 order by t.ord) into pwk, pph from jsonb_array_elements(pw) with ordinality t(e, ord);
  i := p_len + 1;
  while i <= n loop
    if not act then
      if i - p_len + 1 > greatest(lastb, 1) then
        mx := c[i]; mn := c[i]; atr := 0;
        for j in i - p_len + 1 .. i loop if c[j] > mx then mx := c[j]; end if; if c[j] < mn then mn := c[j]; end if; atr := atr + coalesce(tr[j], 0); end loop;
        atr := atr / p_len;
        if atr > 0 and mx / mn - 1 <= p_mult * atr then
          nt := 0; nbt := 0; side := null; tt := array_fill(null::text, array[p_len]);
          for j in i - p_len + 1 .. i loop
            if hh[j] >= mx * (1 - 0.5 * atr) and side is distinct from 'T' then nt := nt + 1; side := 'T'; tt[j - i + p_len] := 'T';
            elsif ll[j] <= mn * (1 + 0.5 * atr) and side is distinct from 'B' then nbt := nbt + 1; side := 'B'; tt[j - i + p_len] := 'B'; end if;
          end loop;
          if nt >= p_tests and nbt >= p_tests then
            act := true; ub := mx; lb := mn; nb := nb + 1; kk := (mx / mn - 1) / atr; batr := atr; pk := null; for j in greatest(1, i - p_len + 1 - 252) .. i - p_len loop if pk is null or c[j] > pk then pk := c[j]; end if; end loop; ddv := case when pk > 0 then c[i - p_len + 1] / pk - 1 end;
            fzv := null; if pwk is not null then for j in reverse array_length(pwk,1) .. 1 loop if pwk[j] < date_trunc('week', d[i - p_len + 1])::date then fzv := pph[j]; exit; end if; end loop; end if;
            for j in i - p_len + 1 .. i loop rh[j] := ub; rl[j] := lb; bx[j] := nb; km[j] := kk; dz[j] := ddv; fz[j] := fzv; tc[j] := tt[j - i + p_len]; end loop;
            ev[i - p_len + 1] := 'start';
          end if;
        end if;
      end if;
    else
      if c[i] > ub * (1 + batr) then ev[i] := 'up'; act := false; lastb := i;
      elsif c[i] < lb * (1 - batr) then ev[i] := 'down'; act := false; lastb := i;
      else rh[i] := ub; rl[i] := lb; bx[i] := nb; km[i] := kk; dz[i] := ddv; fz[i] := fzv; end if;
    end if;
    i := i + 1;
  end loop;
  select jsonb_agg(jsonb_build_array(d[x], round(o[x]::numeric,4), round(hh[x]::numeric,4), round(ll[x]::numeric,4), round(c[x]::numeric,4),
     round(rh[x]::numeric,4), round(rl[x]::numeric,4), ev[x], bx[x], round(km[x]::numeric,2), tc[x], round(dz[x]::numeric,3), fz[x]) order by x) into res from generate_series(1,n) x;
  return res;
end $$;


--
-- Name: cons_test_build(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.cons_test_build() RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
-- Test 75/78 olayları: cons_series(60, 4×ATR, 2 test; kırılım bandın 1 ATR dışında kapanış) ile tüm S&P hisseleri
declare s record; a jsonb; n int; k int; st int; rec jsonb;
begin
  for s in select distinct symbol_id id from sp500_periods where symbol_id is not null and symbol_id not in (select distinct symbol_id from cons_ev) loop
    a := cons_series(s.id, 60, 4, 2); n := coalesce(jsonb_array_length(a), 0);
    insert into cons_ev(symbol_id) values (s.id);
    st := null;
    for k in 0 .. n - 1 loop
      rec := a->k;
      if rec->>7 = 'start' then st := k; end if;
      if st is not null and k = st + 59 then
        insert into cons_ev values (s.id, (a->st->>0)::date, (rec->>0)::date, (rec->>4)::float8, (rec->>5)::float8, (rec->>6)::float8, null, null, (a->st->>11)::float8, a->st->>12);
      end if;
      if rec->>7 in ('up','down') and st is not null then
        update cons_ev set brk_d = (rec->>0)::date, dir = rec->>7 where symbol_id = s.id and start_d = (a->st->>0)::date;
        st := null;
      end if;
    end loop;
  end loop;
  drop table if exists cons_e2;
  create table cons_e2 as
  select e.*, case when e.det_d < '2017-01-01' then 'ana' else 'kontrol' end per,
   case when e.brk_d is not null and e.brk_d <= e.det_d + 365 then e.dir else 'yok' end res
  from cons_ev e where e.start_d is not null and e.det_d >= '2003-09-08'
   and exists (select 1 from sp500_periods p where p.symbol_id=e.symbol_id and e.det_d between p.date_from and coalesce(p.date_to,'2099-01-01'));
  insert into runner_settings(key,value) values ('consev_done', now()::text) on conflict (key) do update set value = excluded.value;
end $$;


--
-- Name: corp_events(integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.corp_events(p_symbol integer) RETURNS jsonb
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
  select coalesce(jsonb_agg(jsonb_build_object('date',date,'kind',kind,'ratio',ratio,'in_price',in_price) order by date),'[]'::jsonb)
  from corp_splits where symbol_id=p_symbol $$;


--
-- Name: corp_split_fix_apply(bigint); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.corp_split_fix_apply(p_symbol bigint) RETURNS integer
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare r record; k int := 0;
begin
  for r in select * from corp_split_fix where symbol_id = p_symbol loop
    if r.eodhd_date is not null then delete from corp_splits where symbol_id = p_symbol and date = r.eodhd_date; end if;
    insert into corp_splits(symbol_id, date, ratio, factor, kind) values (p_symbol, r.date, r.ratio, r.factor, 'split')
      on conflict (symbol_id, date) do update set ratio = excluded.ratio, factor = excluded.factor;
    k := k + 1;
  end loop;
  return k;
end $$;


--
-- Name: ct_adlar(bigint); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.ct_adlar(p_pt bigint) RETURNS text[]
    LANGUAGE sql STABLE
    AS $$ with n as (
   select name ad from public.sh_tickers2 where permaticker=p_pt
   union select a.contraname from public.sh_actions a where a.action in ('namechangefrom','namechangeto') and a.ticker in (select ticker from public.sh_tickers2 where permaticker=p_pt))
 select array_agg(distinct w) from (select lower(regexp_replace(split_part(btrim(ad),' ',1),'[^A-Za-z0-9&-]','','g')) w from n where ad is not null) z
 where length(w)>=2 and w not in ('the','first','american','united','national','international','global','general','new') $$;


--
-- Name: ct_ceyrekler(date); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.ct_ceyrekler(p_d0d date) RETURNS text[]
    LANGUAGE sql IMMUTABLE
    AS $$ select array_agg(to_char(q,'YYYY')||'Q'||extract(quarter from q) order by o)
    from (select (date_trunc('quarter', p_d0d) - interval '1 day' + make_interval(months => 3*k))::date q, o
          from unnest(array[0,-1,1,-2,2,-3,3]) with ordinality u(k,o)) x $$;


--
-- Name: ct_collect(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.ct_collect() RETURNS jsonb
    LANGUAGE plpgsql
    AS $_$
declare r record; j jsonb; v_tr jsonb; v_bas text; v_ad text[]; v_adok boolean; v_kb text; v_tk text; v_bk text; v_sonuc text;
  v_t text; v_q text; v_ileri text; v_bulundu int:=0; v_bos int:=0; v_emin int:=0; v_tekrar int:=0; v_ad_yok boolean;
begin
  for r in select i.*, h.status_code st, h.content c from public.call_transcript_istek i
           join net._http_response h on h.id=i.req and h.created >= i.at where i.durum='gonderildi' loop
    v_t := r.adaylar[r.aday_i]; v_q := r.ceyrek_adaylari[r.ceyrek_i]; v_ileri := 'ceyrek'; v_sonuc := null; v_tk := null; v_bk := null; v_kb := null;
    begin
      if r.st is distinct from 200 or r.c not like '{%' then raise exception 'HTTP % %', r.st, left(r.c,100); end if;
      j := r.c::jsonb;
      if j ? 'Information' or j ? 'Note' then
        update public.call_transcript_istek set durum=case when r.deneme>=6 then 'hata' else 'bekliyor' end, hata=left(coalesce(j->>'Information',j->>'Note'),200) where eid=r.eid;
        v_tekrar := v_tekrar+1; continue;
      end if;
      v_tr := j->'transcript';
      if j ? 'Error Message' then v_sonuc := 'gecersiz_kod'; v_ileri := 'ticker';
      elsif jsonb_typeof(v_tr) is distinct from 'array' or jsonb_array_length(v_tr)=0 then v_sonuc := 'gorusme_yok';
      else
        select string_agg(coalesce(e->>'speaker','')||' '||coalesce(e->>'content',''), ' ' order by o) into v_bas from jsonb_array_elements(v_tr) with ordinality x(e,o) where o<=8;
        v_ad := public.ct_adlar(r.permaticker);
        v_adok := exists (select 1 from unnest(v_ad) w where lower(v_bas) ~ ('\m'||regexp_replace(w,'([.+*?^$()\[\]{}|\\-])','\\\1','g')||'\M'));
        if not v_adok then v_sonuc := 'sirket_adi_yok'; v_ileri := 'ticker';
        else
          select metin into v_kb from public.kazanc_bulten where permaticker=r.permaticker and durum='tamam' and d0d between r.d0d-1 and r.d0d+3 order by abs(d0d-r.d0d) limit 1;
          v_tk := public.ct_donem(v_bas); v_bk := public.ct_donem(v_kb);
          if v_kb is null then v_sonuc := 'bulten_yok';
          elsif split_part(v_tk,'|',1)<>'' and split_part(v_bk,'|',1)<>'' then
            v_sonuc := case when split_part(v_tk,'|',1)=split_part(v_bk,'|',1) then 'eslesti' else 'donem_farkli' end;
          elsif split_part(v_tk,'|',2)<>'' and split_part(v_bk,'|',2)<>'' then
            v_sonuc := case when split_part(v_tk,'|',2)=split_part(v_bk,'|',2) then 'eslesti' else 'donem_farkli' end;
          else v_sonuc := 'donem_belirsiz'; end if;
        end if;
      end if;
      update public.call_transcript_istek set denenen = denenen || jsonb_build_array(jsonb_build_object('t',v_t,'q',v_q,'sonuc',v_sonuc,'gorusme',v_tk,'bulten',v_bk)), hata=null where eid=r.eid;
      if v_sonuc='eslesti' then
        insert into public.call_transcript (eid, permaticker, sorgu_ticker, d0d, av_ceyrek, paragraf_no, konusmaci, unvan, metin, sentiment)
        select r.eid, r.permaticker, v_t, r.d0d, v_q, o::int, e->>'speaker', e->>'title', e->>'content',
               case when e->>'sentiment' ~ '^-?[0-9.]+$' then (e->>'sentiment')::numeric end
        from jsonb_array_elements(v_tr) with ordinality x(e,o)
        on conflict (eid, av_ceyrek, paragraf_no) do update set metin=excluded.metin, konusmaci=excluded.konusmaci, unvan=excluded.unvan, sentiment=excluded.sentiment, cekildi=now();
        update public.call_transcript_istek set durum='bulundu', bulunan_ticker=v_t, bulunan_ceyrek=v_q where eid=r.eid;
        v_bulundu := v_bulundu+1; continue;
      end if;
      -- sonraki aday
      if v_ileri='ceyrek' and r.ceyrek_i < array_length(r.ceyrek_adaylari,1) then
        update public.call_transcript_istek set ceyrek_i=ceyrek_i+1, durum='bekliyor', deneme=0 where eid=r.eid;
      elsif r.aday_i < array_length(r.adaylar,1) then
        update public.call_transcript_istek set aday_i=aday_i+1, ceyrek_i=1, durum='bekliyor', deneme=0 where eid=r.eid;
      else
        select exists(select 1 from jsonb_array_elements(denenen) d where d->>'sonuc' in ('donem_belirsiz','bulten_yok')) into v_ad_yok from public.call_transcript_istek where eid=r.eid;
        update public.call_transcript_istek set durum=case when v_ad_yok then 'emin_degil' else 'bos' end where eid=r.eid;
        insert into public.call_transcript_bos (eid, denenen, cevap)
        select eid, denenen, case when v_ad_yok then 'Şirket adı tutan görüşme(ler) var ama dönem bültenle doğrulanamadı (donem_belirsiz/bulten_yok) — alınmadı'
                                  when exists(select 1 from jsonb_array_elements(denenen) d where d->>'sonuc'='donem_farkli') then 'Şirket görüşmesi var ama hiçbir aday çeyrek bülten dönemiyle eşleşmedi'
                                  when exists(select 1 from jsonb_array_elements(denenen) d where d->>'sonuc'='sirket_adi_yok') then 'Gelen metin(ler) başka şirkete ait (şirket adı yok); doğru görüşme bulunamadı'
                                  else 'Hiçbir ticker/çeyrek adayında görüşme yok' end
        from public.call_transcript_istek where eid=r.eid
        on conflict (eid) do update set denenen=excluded.denenen, cevap=excluded.cevap, guncellendi=now();
        if v_ad_yok then v_emin := v_emin+1; else v_bos := v_bos+1; end if;
      end if;
    exception when others then
      update public.call_transcript_istek set durum=case when r.deneme>=4 then 'hata' else 'bekliyor' end, hata=left(sqlerrm,200) where eid=r.eid;
      v_tekrar := v_tekrar+1;
    end;
  end loop;
  return jsonb_build_object('bulundu',v_bulundu,'bos',v_bos,'emin_degil',v_emin,'tekrar',v_tekrar,
    'sirada',(select count(*) from public.call_transcript_istek where durum in ('bekliyor','gonderildi')));
end $_$;


--
-- Name: ct_donem(text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.ct_donem(p_t text) RETURNS text
    LANGUAGE plpgsql IMMUTABLE
    AS $$
declare s text := lower(regexp_replace(left(coalesce(p_t,''), 5000), '\s+', ' ', 'g'));
  v_q text; v_qp int; v_e text; m text[]; p int;
  pa constant text := '(first|second|third|fourth) (?:fiscal )?quarter(?: of| and full| and fiscal| and)?(?: fiscal)?(?: full)?(?: year)?,? ((?:19|20)[0-9][0-9])\M';
  pb constant text := '\m(?:fiscal )?(?:year )?((?:19|20)[0-9][0-9]) (first|second|third|fourth) quarter';
  pc constant text := '\mq([1-4]) (?:fiscal )?(?:year )?((?:19|20)[0-9][0-9])\M';
  pe constant text := '(?:months|quarter|period|year) ended (january|february|march|april|may|june|july|august|september|october|november|december) [0-9]{1,2},? ((?:19|20)[0-9][0-9])';
  qn constant jsonb := '{"first":1,"second":2,"third":3,"fourth":4}';
  mn constant jsonb := '{"january":1,"february":2,"march":3,"april":4,"may":5,"june":6,"july":7,"august":8,"september":9,"october":10,"november":11,"december":12}';
begin
  p := regexp_instr(s, pa);
  if p > 0 then m := regexp_match(s, pa); v_q := 'Q'||(qn->>m[1])||'/'||m[2]; v_qp := p; end if;
  p := regexp_instr(s, pb);
  if p > 0 and (v_qp is null or p < v_qp) then m := regexp_match(s, pb); v_q := 'Q'||(qn->>m[2])||'/'||m[1]; v_qp := p; end if;
  p := regexp_instr(s, pc);
  if p > 0 and (v_qp is null or p < v_qp) then m := regexp_match(s, pc); v_q := 'Q'||m[1]||'/'||m[2]; v_qp := p; end if;
  m := regexp_match(s, pe);
  if m is not null then v_e := 'E'||m[2]||'-'||lpad(mn->>m[1],2,'0'); end if;
  return coalesce(v_q,'')||'|'||coalesce(v_e,'');
end $$;


--
-- Name: ct_fire(integer, numeric); Type: PROCEDURE; Schema: public; Owner: -
--

CREATE PROCEDURE public.ct_fire(IN p_n integer, IN p_bekle numeric DEFAULT 1.2)
    LANGUAGE plpgsql
    AS $$
declare r record; v_key text;
begin
  select value into v_key from public.runner_settings where key='av_key';
  for r in select eid, adaylar[aday_i] t, ceyrek_adaylari[ceyrek_i] q from public.call_transcript_istek where durum='bekliyor' order by eid limit p_n loop
    update public.call_transcript_istek set req = net.http_get('https://www.alphavantage.co/query?function=EARNINGS_CALL_TRANSCRIPT&symbol='||replace(r.t,'.','-')||'&quarter='||r.q||'&apikey='||v_key, timeout_milliseconds := 60000),
      at=now(), durum='gonderildi', deneme=deneme+1 where eid=r.eid;
    commit;
    perform pg_sleep(p_bekle);
  end loop;
end $$;


--
-- Name: ct_yukle(text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.ct_yukle(p text) RETURNS integer
    LANGUAGE plpgsql
    AS $$
declare v_n int;
begin
  with x as (select split_part(r,',',1)::bigint eid, split_part(r,',',2)::bigint pt, split_part(r,',',3) t, to_date(split_part(r,',',4),'YYMMDD') d
             from unnest(string_to_array(p,';')) r where btrim(r)<>''),
  i as (insert into public.call_transcript_istek (eid, permaticker, ticker, d0d, adaylar, ceyrek_adaylari)
        select eid, pt, t, d, public.sn_adaylar(t, pt, d), public.ct_ceyrekler(d) from x
        on conflict (eid) do update set permaticker=excluded.permaticker, ticker=excluded.ticker, d0d=excluded.d0d, adaylar=excluded.adaylar, ceyrek_adaylari=excluded.ceyrek_adaylari
          where public.call_transcript_istek.durum not in ('bulundu') returning 1)
  select count(*) into v_n from i;
  return v_n;
end $$;


--
-- Name: cuph_build_all(); Type: PROCEDURE; Schema: public; Owner: -
--

CREATE PROCEDURE public.cuph_build_all()
    LANGUAGE plpgsql
    AS $$
declare r record; k int := 0; res jsonb;
begin
  set statement_timeout = 0;
  for r in select distinct symbol_id id from sp500_periods s where not exists (select 1 from cuph_build_done d where d.symbol_id=s.symbol_id) loop
    begin
      res := cuph_series(r.id, 12, 1.4);
      delete from cuph_ev where symbol_id=r.id;
      insert into cuph_ev(symbol_id, start_d, break_d, dep, hdep, pre, in_sp)
      with x as (select (e->>0)::date t, e->>7 ev, (e->>8)::int bx, (e->>9)::numeric dep, (e->>11)::numeric hd, (e->>12)::numeric pre from jsonb_array_elements(res) e),
      s as (select bx, t start_d, dep, hd, pre from x where ev='start'),
      u as (select x.t, (select max(bx) from x x2 where x2.t < x.t) bx from x where ev='up')
      select r.id, s.start_d, u.t, s.dep, s.hd, s.pre,
        exists (select 1 from sp500_periods m where m.symbol_id=r.id and u.t between m.date_from and coalesce(m.date_to,'2099-01-01'))
      from s join u on u.bx=s.bx;
      insert into cuph_build_done values (r.id, null) on conflict do nothing;
    exception when others then insert into cuph_build_done values (r.id, sqlerrm) on conflict do nothing;
    end;
    k := k + 1; if k % 10 = 0 then commit; end if;
  end loop;
  perform cron.unschedule('cuphbuild');
  commit;
end $$;


--
-- Name: cuph_label_list(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.cuph_label_list() RETURNS jsonb
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
 select coalesce(jsonb_agg(jsonb_build_object('ord',s.ord,'symbol_id',s.symbol_id,'code',y.code,'start',s.start_d,'end',s.end_d,'label',s.label) order by s.ord),'[]'::jsonb) from cuph_label_sample s join symbols y on y.id=s.symbol_id $$;


--
-- Name: cuph_label_put(bigint, date, text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.cuph_label_put(p_symbol bigint, p_start date, p_label text) RETURNS void
    LANGUAGE sql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
 insert into cuph_label (symbol_id, start_d, label) values (p_symbol, p_start, p_label)
 on conflict (symbol_id, start_d) do update set label = excluded.label, labeled_at = now() $$;


--
-- Name: cuph_label_set(integer, text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.cuph_label_set(p_ord integer, p_label text) RETURNS void
    LANGUAGE sql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
 update cuph_label_sample set label = p_label, labeled_at = now() where ord = p_ord and p_label in ('evet','hayir','emin_degil') $$;


--
-- Name: cuph_list(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.cuph_list() RETURNS jsonb
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
 select coalesce(jsonb_agg(jsonb_build_object('symbol_id',e.symbol_id,'code',y.code,'start',e.start_d,'end',e.break_d,'a',e.dep,'b',e.hdep,'label',l.label,'note',l.note) order by e.break_d desc),'[]'::jsonb)
 from cuph_ev e join symbols y on y.id=e.symbol_id left join catalog_label l on l.code='AR_CUPH' and l.symbol_id=e.symbol_id and l.start_d=e.start_d where e.in_sp $$;


--
-- Name: cuph_random_event(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.cuph_random_event() RETURNS jsonb
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
 -- Cup & handle olaylarından rastgele biri (kırılım S&P üyeliği içinde)
 select jsonb_build_object('symbol_id', e.symbol_id, 'start', e.start_d) from cuph_ev e where e.in_sp order by random() limit 1 $$;


--
-- Name: cuph_series(bigint, integer, double precision); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.cuph_series(p_symbol bigint, p_maxh integer DEFAULT 12, p_vol double precision DEFAULT 1.4) RETURNS jsonb
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
-- Cup & handle motoru v2 (Katalog), haftalık düzeltilmiş fiyat ve adet hacim. O'Neil ölçüleri. Efe onayı 2026-11-10; v8: kırılım hacmi günlük (pivotun üstündeki ilk günlük kapanış, adet hacim ≥ p_vol × 50 gün ortalaması). v7: V şartı = dip kasenin %20–80'lik orta kısmında, iniş ve çıkış en az 2'şer hafta. v6: handle dibi sağ taraf tepe haftasından sonraki haftalardan ölçülür. v5: iniş ve dönüş haftalık kapanışla ölçülür (aralık içi iğneler değil). v4: handle sağ taraf tepesinde başlar; handle içinde yeni dip handle'ı bitirmez. v3 düzeltmeleri aynı gün (v2 tepedeki yuvarlak haftaları erken dönüş sayıyordu) (Efe: v1 kase değil yatay bant buluyordu).
--  Sol tepe L: hafta yükseği önceki 4 haftanın en yükseği. Önceki trend: yüksek[L] / önceki 26 haftanın en düşüğü − 1 ≥ %30.
--  Kase (U): L+1 .. j−1 arasında hiçbir hafta yüksek[L]'yi aşmaz. Dip b = aradaki en düşük. İniş: L+2 .. b arasında yüksek < 0,90 × yüksek[L] (yatay bant değil, gerçek düşüş).
--   Sağ taraf j = dipten sonra yükseğin ilk kez ≥ 0,90 × yüksek[L] olduğu hafta. b − L ≥ 3 ve j − b ≥ 3 hafta (V değil). j − L = 7–65 hafta. Derinlik 1 − dip / yüksek[L] = %12–35.
--  Handle: j'den k'ye, en az 1 hafta geri çekilme (k ≥ j+1), en fazla 6 hafta. Pivot = handle en yükseği (≤ 1,05 × yüksek[L]). Handle dibi: kasenin yükselişinin (dip → sağ taraf tepesi) en fazla 1/3'ü geri verilir (v9); derinlik ≤ p_maxh% ve < kase derinliğinin yarısı; handle'ın son haftasının kapanışı pivotun altında.
--   Handle ortalama adet hacmi < kaseden önceki... handle'dan önceki 10 haftanın ortalaması.
--  Kırılım: k+1 haftası kapanış > pivot ve adet hacim ≥ p_vol × önceki 10 hafta ortalaması. Hacimsiz geçiş ya da handle dibinin altına kapanış: aday biter.
-- Çıktı: [hafta, açılış, yüksek, düşük, kapanış, pivot, handle dibi, olay, no, kase derinliği %, işaret, handle derinliği %, önceki trend %, bölüm (K: kase, H: handle), kase dibi]
declare d date[]; o float8[]; hh float8[]; ll float8[]; c float8[]; v float8[]; n int;
  L int; j int; k int; b int; w int; mn float8; dep float8; pre float8; piv float8; hlo float8; hdep float8; vh float8; vp float8; vb float8; mid float8;
  top_ float8[]; bot_ float8[]; ev text[]; bx int[]; dk float8[]; tc text[]; hd float8[]; pr text[]; part text[]; cl_ float8[];
  nb int := 0; dd_ date[]; dc float8[]; dv float8[]; da float8[]; ws int[]; nd int; q int; bd int; brk bool; found bool; ok bool; nextL int := 1; res jsonb;
begin
  select array_agg(wk order by wk), array_agg(op_ order by wk), array_agg(hi order by wk), array_agg(lo order by wk), array_agg(cl order by wk), array_agg(vo order by wk)
    into d, o, hh, ll, c, v
  from (select date_trunc('week', date)::date wk,
               (array_agg(coalesce(open,close)*coalesce(adj_factor,1) order by date))[1] op_,
               max(high*coalesce(adj_factor,1)) hi, min(low*coalesce(adj_factor,1)) lo,
               (array_agg(close*coalesce(adj_factor,1) order by date desc))[1] cl, sum(volume*coalesce(vol_factor,1)) vo
        from daily_bars where symbol_id=p_symbol group by 1) z;
  n := coalesce(array_length(d,1),0);
  if n = 0 then return '[]'::jsonb; end if;
  select array_agg(date order by date), array_agg(close*coalesce(adj_factor,1) order by date), array_agg(volume*coalesce(vol_factor,1) order by date) into dd_, dc, dv from daily_bars where symbol_id=p_symbol;
  nd := array_length(dd_,1); da := array_fill(null::float8, array[nd]);
  for q in 51 .. nd loop da[q] := 0; for w in q-50 .. q-1 loop da[q] := da[q] + coalesce(dv[w],0); end loop; da[q] := da[q] / 50; end loop;
  ws := array_fill(null::int, array[n+1]); w := 1;
  for q in 1 .. nd loop while w <= n and date_trunc('week', dd_[q])::date > d[w] loop w := w + 1; end loop; if w <= n and ws[w] is null then ws[w] := q; end if; end loop;
  ws[n+1] := nd + 1;
  top_ := array_fill(null::float8, array[n]); bot_ := top_; dk := top_; hd := top_; cl_ := top_; ev := array_fill(null::text, array[n]); tc := ev; pr := ev; part := ev; bx := array_fill(null::int, array[n]);
  L := 27;
  while L <= n - 12 loop
    found := false;
    if L >= nextL then
      ok := true;
      for w in L-4 .. L-1 loop if hh[w] > hh[L] then ok := false; end if; end loop;
      if ok then
        mn := null; for w in L-26 .. L-1 loop if mn is null or ll[w] < mn then mn := ll[w]; end if; end loop;
        pre := hh[L] / nullif(mn,0) - 1; ok := coalesce(pre >= 0.30, false);
      end if;
      if ok then
        -- kase: sol tepeden sonra 0,90 eşiğine dönülen ilk hafta j; aradaki her hafta sol tepenin altında
        b := null; mn := null; j := null;
        for w in L+1 .. least(n-2, L+65) loop
          if hh[w] > hh[L] then exit; end if;                       -- kase içinde sol tepe aşılamaz
          if b is null then
            if c[w] < 0.90 * hh[L] then b := w; mn := ll[w];          -- iniş başladı (fiyat %90 altına indi)
            elsif w > L + 8 then exit; end if;                       -- 8 haftada inmediyse yatay, kase değil
          else
            if ll[w] < mn then mn := ll[w]; b := w; end if;
            if c[w] >= 0.90 * hh[L] and w > b then
              j := w;
              exit;
            end if;
          end if;
        end loop;
        -- L+1 haftası hâlâ tepe bölgesinde olabilir (ilk hafta); iniş şartı: L+2..b arası 0,90 altında (döngü bunu sağlıyor)
        if j is not null and j - L between 7 and 65 and b - L >= 2 and j - b >= 2 and (b - L)::float8 / (j - L) between 0.2 and 0.8 then
          dep := 1 - mn / hh[L];
          if dep between 0.12 and 0.35 then
            while j < n - 2 and j - L < 65 and hh[j+1] > hh[j] and hh[j+1] <= hh[L] * 1.05 loop j := j + 1; end loop;
            mid := hh[j] - (hh[j] - mn) / 3.0;  -- v9 (Efe, 2026-11-11): handle kasenin yükselişinin en fazla 1/3'ünü geri verir (StockCharts/AAII)
            piv := hh[j]; hlo := c[j]; k := j;
            while k <= least(n-1, j+5) loop
              if hh[k] > piv then piv := hh[k]; end if;
              if k > j and ll[k] < hlo then hlo := ll[k]; end if;
              exit when piv > hh[L] * 1.05 or hlo < mid;
              hdep := 1 - hlo / piv;
              exit when hdep > p_maxh / 100.0 or hdep >= dep / 2;
              if c[k+1] > piv then
                if k >= j+1 and c[k] < piv then
                  vh := 0; for w in j .. k loop vh := vh + v[w]; end loop; vh := vh / (k - j + 1);
                  vp := 0; for w in j-10 .. j-1 loop vp := vp + v[w]; end loop; vp := vp / 10;
                  brk := false; bd := null;
                  for q in ws[k+1] .. coalesce(ws[k+2], nd+1) - 1 loop
                    if dc[q] > piv then bd := q; brk := da[q] is not null and dv[q] >= p_vol * da[q]; exit; end if;
                  end loop;
                  if vh < vp and brk then
                    nb := nb + 1;
                    for w in L .. k loop bx[w] := nb; dk[w] := round((dep*100)::numeric,1); hd[w] := round((hdep*100)::numeric,1); pr[w] := round((pre*100)::numeric)::text; cl_[w] := mn; part[w] := case when w >= j then 'H' else 'K' end; top_[w] := piv; bot_[w] := hlo; end loop;
                    ev[L] := 'start'; ev[k+1] := 'up'; tc[L] := 'T'; tc[b] := 'B'; tc[j] := 'T';
                    found := true; nextL := k + 2;
                  end if;
                end if;
                exit;
              end if;
              k := k + 1;
            end loop;
          end if;
        end if;
      end if;
    end if;
    L := case when found then nextL else L + 1 end;
  end loop;
  select jsonb_agg(jsonb_build_array(d[x], round(o[x]::numeric,4), round(hh[x]::numeric,4), round(ll[x]::numeric,4), round(c[x]::numeric,4),
     round(top_[x]::numeric,4), round(bot_[x]::numeric,4), ev[x], bx[x], dk[x], tc[x], hd[x], pr[x], part[x], round(cl_[x]::numeric,4)) order by x) into res from generate_series(1,n) x;
  return res;
end $$;


--
-- Name: data_status(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.data_status() RETURNS jsonb
    LANGUAGE sql STABLE
    SET search_path TO 'public'
    AS $$
SELECT jsonb_build_object(
  'symbols', COALESCE((SELECT jsonb_agg(x ORDER BY x->>'market') FROM (
     SELECT jsonb_build_object('market', COALESCE(market, exchange),
       'active', count(*) FILTER (WHERE NOT is_delisted),
       'delisted', count(*) FILTER (WHERE is_delisted)) x
     FROM symbols GROUP BY COALESCE(market, exchange)) s), '[]'::jsonb),
  'bars', COALESCE((SELECT jsonb_agg(x) FROM (
     SELECT jsonb_build_object('table', d.table_name, 'market', COALESCE(s.market, s.exchange, '—'),
       'symbols', count(DISTINCT d.symbol_id), 'first', min(d.date_from), 'last', max(d.date_to),
       'rows', COALESCE(sum(d.row_count),0)) x
     FROM data_loads d LEFT JOIN symbols s ON s.id = d.symbol_id
     WHERE d.table_name IN ('daily_bars','minute_bars')
     GROUP BY d.table_name, COALESCE(s.market, s.exchange, '—')
     ORDER BY d.table_name, 1) b), '[]'::jsonb),
  'events', COALESCE((SELECT jsonb_agg(x) FROM (
     SELECT jsonb_build_object('type', event_type, 'count', count(*), 'first', min(event_date), 'last', max(event_date)) x
     FROM events GROUP BY event_type ORDER BY event_type) e), '[]'::jsonb),
  'macro', COALESCE((SELECT jsonb_agg(x) FROM (
     SELECT jsonb_build_object('code', c.code, 'name', i.name, 'first', c.f, 'last', c.l) x
     FROM (SELECT series_code code, min(date) f, max(date) l FROM macro_series GROUP BY series_code
           UNION SELECT series_code, NULL, NULL FROM macro_series_info
           WHERE series_code NOT IN (SELECT DISTINCT series_code FROM macro_series)) c
     LEFT JOIN macro_series_info i ON i.series_code = c.code ORDER BY c.code) m), '[]'::jsonb)
);
$$;


--
-- Name: db_total_size(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.db_total_size() RETURNS bigint
    LANGUAGE sql STABLE
    SET search_path TO 'public'
    AS $$ SELECT pg_database_size(current_database())::bigint $$;


--
-- Name: del_tick(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.del_tick() RETURNS integer
    LANGUAGE plpgsql
    SET statement_timeout TO '0'
    AS $_$
declare ids bigint[]; t text;
begin
  select array_agg(id) into ids from (select id from del_cand where not done order by id limit 200 for update skip locked) x;
  if ids is null then perform cron.unschedule(jobname) from cron.job where jobname like 'del-q%'; return 0; end if;
  insert into bk_daily_bars select * from daily_bars where symbol_id = any(ids);
  insert into bk_corp_splits select * from corp_splits where symbol_id = any(ids);
  insert into bk_corp_divs select * from corp_divs where symbol_id = any(ids);
  insert into bk_symbols select * from symbols where id = any(ids);
  foreach t in array array['daily_bars','minute_bars','events','data_loads','samples','fund_snapshot','shares_history','fin_q','eps_hist','dq_flags','symbol_range','symbol_stats','corp_splits','corp_divs','load_batches','corp_split_fix'] loop
    execute format('delete from %I where symbol_id = any($1)', t) using ids;
  end loop;
  delete from symbols where id = any(ids);
  update del_cand set done=true where id = any(ids);
  return array_length(ids,1);
end $_$;


--
-- Name: divs_verify(bigint); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.divs_verify(p_symbol bigint) RETURNS void
    LANGUAGE sql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
  -- Yalnız büyük (önceki kapanışın %10'undan fazla) ve split/spin-off ile aynı güne denk gelen temettü çift kayıt sayılır
  update corp_divs v set ignored = exists (select 1 from corp_splits s where s.symbol_id=v.symbol_id and s.in_price and abs(s.date - v.date) <= 1)
    and v.value > 0.10 * coalesce((select close from daily_bars where symbol_id=v.symbol_id and date < v.date order by date desc limit 1), 1e12)
  where v.symbol_id=p_symbol $$;


--
-- Name: dq_bars(integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.dq_bars(p_symbol integer) RETURNS jsonb
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
  select coalesce(jsonb_agg(jsonb_build_array(date,open,high,low,close,adj_close,volume*coalesce(vol_factor,1),adj_factor,split_factor) order by date),'[]'::jsonb)
  from daily_bars where symbol_id=p_symbol $$;


--
-- Name: dq_queue_tick(integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.dq_queue_tick(n integer DEFAULT 40) RETURNS integer
    LANGUAGE plpgsql
    AS $$
declare r record; k int := 0;
begin
  perform set_config('statement_timeout','0',true);
  for r in select symbol_id from _dq_queue limit n loop
    begin
      perform dq_run_all(r.symbol_id::int);
    exception when others then insert into _dq_err values (r.symbol_id, sqlerrm);
    end;
    delete from _dq_queue where symbol_id=r.symbol_id; k := k+1;
  end loop;
  return k;
end $$;


--
-- Name: dq_run(integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.dq_run(p_symbol integer) RETURNS integer
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $_$
declare last_d date;
begin
  delete from dq_flags where symbol_id=p_symbol;
  select max(date) into last_d from daily_bars where symbol_id=p_symbol;
  -- Düz bar: O=H=L=C ardışık ≥5 bar (son 90 günde ise şüpheli)
  insert into dq_flags(symbol_id,date_from,date_to,rule,severity,note)
  select p_symbol, min(date), max(date), 'düz bar', case when max(date) >= last_d - 90 then 'şüpheli' else 'uyarı' end,
    'Sadece kapanış fiyatı var (açılış/yüksek/düşük yok), '||count(*)||' bar'
  from (select date, flat, sum(case when flat then 0 else 1 end) over (order by date) g
        from (select date, (high=low and open=close) flat from daily_bars where symbol_id=p_symbol) a) b
  where flat group by g having count(*)>=5;
  -- Hacim yok: ardışık ≥5 bar
  insert into dq_flags(symbol_id,date_from,date_to,rule,severity,note)
  select p_symbol, min(date), max(date), 'hacim yok', 'uyarı', 'Hacim verisi yok, '||count(*)||' bar'
  from (select date, nov, sum(case when nov then 0 else 1 end) over (order by date) g
        from (select date, coalesce(volume,0)=0 nov from daily_bars where symbol_id=p_symbol) a) b
  where nov group by g having count(*)>=5;
  -- Hacim kırılması: sonraki 60 günün medyan hacmi önceki 60 günün medyanının %15'inden az (kaynak/birim değişimi; medyan tek günlük patlamalardan etkilenmez)
  insert into dq_flags(symbol_id,date_from,date_to,rule,severity,note)
  select p_symbol, min(date), max(date), 'hacim kırılması', 'şüpheli',
    'Hacim seviyesi kalıcı düştü: önceki 60 gün medyan '||round(max(prev)::numeric)||', sonraki 60 gün medyan '||round(min(nxt)::numeric)
  from (select date, prev, nxt, hit, sum(case when hit then 0 else 1 end) over (order by date) g
        from (select date, arr_median(pa) prev, arr_median(na) nxt,
                     coalesce(cardinality(pa)=60 and cardinality(na)=60 and arr_median(pa)>0 and arr_median(na) < arr_median(pa)*0.15, false) hit
              from (select date, array_agg((volume*coalesce(vol_factor,1))::float8) over (order by date rows between 60 preceding and 1 preceding) pa,
                           array_agg((volume*coalesce(vol_factor,1))::float8) over (order by date rows between current row and 59 following) na
                    from daily_bars where symbol_id=p_symbol) w) a) b
  where hit group by g;
  -- Büyük günlük hareket (düzeltilmiş fiyatla |getiri| > %15): gözle kontrol
  insert into dq_flags(symbol_id,date_from,date_to,rule,severity,note)
  select p_symbol, date, date, 'büyük hareket', 'uyarı', 'Günlük değişim %'||round((100*r)::numeric,1)||' — gözle kontrol et'
  from (select date, (p/nullif(lag(p) over (order by date),0)-1)::float8 r
        from (select date, close*coalesce(adj_factor,1) p from daily_bars where symbol_id=p_symbol) x) a where abs(r)>0.15;
  -- Tarih boşluğu > 7 takvim günü
  insert into dq_flags(symbol_id,date_from,date_to,rule,severity,note)
  select p_symbol, pd, date, 'tarih boşluğu', 'uyarı', (date-pd)||' gün veri yok'
  from (select date, lag(date) over (order by date) pd from daily_bars where symbol_id=p_symbol) a where date-pd>7;
  -- Bozuk fiyat
  insert into dq_flags(symbol_id,date_from,date_to,rule,severity,note)
  select p_symbol, date, date, 'bozuk fiyat', 'şüpheli', 'Fiyat sıfır/negatif ya da yüksek < düşük'
  from daily_bars where symbol_id=p_symbol and (close<=0 or low<=0 or high<low);
  -- Split kaydı ham fiyatta görünmüyor (düzeltmede yok sayıldı)
  insert into dq_flags(symbol_id,date_from,date_to,rule,severity,note)
  select p_symbol, date, date, 'split görünmüyor', 'uyarı', kind||' '||ratio||' kaydı var ama ham fiyatta sıçrama yok; düzeltmede kullanılmadı'
  from corp_splits where symbol_id=p_symbol and in_price = false;
  -- Spin-off düzeltmesi tutmuyor: spin-off günü düzeltilmiş getiri |%10|'dan büyük
  insert into dq_flags(symbol_id,date_from,date_to,rule,severity,note)
  select p_symbol, x.d, x.d, 'spin-off', 'şüpheli', 'Spin-off ('||x.ratio||') günü düzeltilmiş fiyat %'||round((100*x.r)::numeric,1)||' değişti; bu günü içeren getiriler güvenilmez'
  from (select s.date d, s.ratio,
          ((select close*adj_factor from daily_bars where symbol_id=p_symbol and date>=s.date order by date limit 1) /
           nullif((select close*adj_factor from daily_bars where symbol_id=p_symbol and date<s.date order by date desc limit 1),0) - 1)::float8 r
        from corp_splits s where s.symbol_id=p_symbol and s.kind='spin-off') x where abs(x.r) > 0.10;
  -- Düzeltme farkı: bizim düzeltilmiş kapanış EODHD'den %2'den fazla farklı
  insert into dq_flags(symbol_id,date_from,date_to,rule,severity,note)
  select p_symbol, min(date), max(date), 'düzeltme farkı', 'uyarı',
    'EODHD''nin kendi düzeltmesi farklı (bizim hesap esas) (en çok %'||round((100*max(abs(r-1)))::numeric,1)||'), '||count(*)||' bar'
  from (select date, r, bad, sum(case when bad then 0 else 1 end) over (order by date) g
        from (select date, r, abs(r - 1) > 0.02 bad
              from (select date, (close*adj_factor/nullif(adj_close,0))::float8
                      / first_value((close*adj_factor/nullif(adj_close,0))::float8) over (order by date desc) r
                    from daily_bars where symbol_id=p_symbol and adj_factor is not null and adj_close > 0) z) a) b
  where bad group by g;
  -- Düşük likidite: 20 günlük ort. nominal hacim (ham fiyat × ham hacim) < $5M, en az 20 bar
  insert into dq_flags(symbol_id,date_from,date_to,rule,severity,note)
  select p_symbol, min(date), max(date), 'düşük likidite', 'uyarı', '20 günlük ort. nominal hacim $5M altında, '||count(*)||' bar'
  from (select date, low_liq, sum(case when low_liq then 0 else 1 end) over (order by date) g
        from (select date, avg(close*volume*coalesce(vol_factor,1)*coalesce(split_factor,1)) over (order by date rows between 19 preceding and current row) < 5e6 low_liq
              from daily_bars where symbol_id=p_symbol) a) b
  where low_liq and exists (select 1 from symbols where id=p_symbol and market <> 'Endeks') group by g having count(*) >= 20;
  -- Çift kayıt: aynı gün hem split/spin-off hem temettü (temettü yok sayıldı)
  insert into dq_flags(symbol_id,date_from,date_to,rule,severity,note)
  select p_symbol, date, date, 'çift kayıt', 'uyarı', 'Aynı gün split/spin-off ve $'||round(value::numeric,2)||' temettü kaydı var; temettü yok sayıldı'
  from corp_divs where symbol_id=p_symbol and ignored;
  -- Eksik kapsam
  insert into dq_flags(symbol_id,date_from,date_to,rule,severity,note)
  select p_symbol, p.date_from, coalesce(p.date_to, last_d), 'eksik kapsam', 'uyarı',
    'S&P üyeliği '||p.date_from||' – '||coalesce(p.date_to::text,'bugün')||', veri '||(select min(date) from daily_bars where symbol_id=p_symbol)||' – '||last_d
  from sp500_periods p where p.symbol_id=p_symbol
    and ((select min(date) from daily_bars where symbol_id=p_symbol) > p.date_from + 30
         or (p.date_to is not null and last_d < p.date_to - 30));
  -- Üyelik tutarlılığı: S&P üyeliği sırasında medyan nominal hacim < $1M ya da barların %20'den fazlası düz → veri yanlış şirkete ait olabilir
  insert into dq_flags(symbol_id,date_from,date_to,rule,severity,note)
  select p_symbol, min(d.date), max(d.date), 'üyelikle uyuşmuyor', 'şüpheli',
    'S&P üyeliği sırasında medyan nominal hacim $'||round((percentile_cont(0.5) within group (order by d.close*d.volume*coalesce(d.vol_factor,1)*coalesce(d.split_factor,1)))::numeric/1e6,2)||'M, düz bar %'||round(100*avg((d.high=d.low)::int))||' — veri bu şirkete ait görünmüyor'
  from daily_bars d join sp500_periods p on p.symbol_id=d.symbol_id and d.date between p.date_from and coalesce(p.date_to,'2099-01-01')
  where d.symbol_id=p_symbol
  having count(*) > 20 and (percentile_cont(0.5) within group (order by d.close*d.volume*coalesce(d.vol_factor,1)*coalesce(d.split_factor,1)) < 1e6 or avg((d.high=d.low)::int) > 0.2);
  -- Ölü kuyruk: S&P çıkışından sonra seri sonuna kadar her 60 günlük pencerede barların yarıdan fazlası hacimsiz/düz
  insert into dq_flags(symbol_id,date_from,date_to,rule,severity,note)
  select p_symbol, min(date), max(date), 'ölü kuyruk', 'şüpheli', 'Bu tarihten sonra işlem yok denecek kadar az (hacim 0 / düz bar); '||count(*)||' bar kullanılmamalı'
  from (select date, min(case when dead > 0.5 then 1 else 0 end) over (order by date desc rows between unbounded preceding and current row) all_dead
        from (select date, avg(case when coalesce(volume,0)=0 or high=low then 1 else 0 end) over (order by date rows between current row and 59 following) dead
              from daily_bars where symbol_id=p_symbol) w) x
  where all_dead = 1 and date > coalesce((select max(coalesce(date_to,'2099-01-01')) from sp500_periods where symbol_id=p_symbol), '1900-01-01')
  having count(*) >= 20;
  return (select count(*) from dq_flags where symbol_id=p_symbol);
end $_$;


--
-- Name: dq_run_all(integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.dq_run_all(p_symbol integer) RETURNS integer
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare n int; begin n := dq_run(p_symbol); perform symbol_stats_refresh(p_symbol); return n; end $$;


--
-- Name: dq_symbols(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.dq_symbols() RETURNS jsonb
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
  select coalesce(jsonb_agg(x order by x->>'code'),'[]'::jsonb) from (
    select jsonb_build_object('id',s.id,'code',s.code||'.'||s.exchange,'name',s.name,'market',s.market,
      'universes', array_remove(array[
        case when s.market='Endeks' or s.code='SPY' then 'Endeks' end,
        case when exists (select 1 from sp500_periods p where p.symbol_id=s.id) then 'S&P 500' end,
        case when exists (select 1 from ms_members m where m.symbol_id=s.id and m.cluster='mid') then 'US mid cap' end,
        case when exists (select 1 from ms_members m where m.symbol_id=s.id and m.cluster='small') then 'US small cap' end,
        case when s.market='BIST hisse' then 'BIST' end,
        case when s.market='FX' then 'FX' end], null),
      'sp', (select jsonb_agg(jsonb_build_object('from',p.date_from,'to',p.date_to) order by p.date_from) from sp500_periods p where p.symbol_id=s.id),
      'first',t.first_date,'last',t.last_date,'bars',coalesce(t.n_bars,0),'suspect',coalesce(t.suspect,0),'warn',coalesce(t.warn,0)) x
    from symbols s left join symbol_stats t on t.symbol_id=s.id
    -- Mid/small adaylarından yalnız yıllık listelere (ms_members) girenler; yardımcı sembollerden yalnız SPY
    where (coalesce(s.extra->>'aday','') <> 'midsmall' or exists (select 1 from ms_members m where m.symbol_id=s.id))
      and (s.extra->>'yardimci' is null or s.code='SPY')) q $$;


--
-- Name: drop_orphan_symbols(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.drop_orphan_symbols() RETURNS integer
    LANGUAGE plpgsql
    AS $$
-- keep_symbols.why boş olan (hiçbir evrene ait olmayan) sembolleri siler; barları daily_bars_deleted'a yedeklenir.
declare n int;
begin
  perform set_config('statement_timeout','0',true);
  create temp table _x on commit drop as select id from keep_symbols where why is null;
  insert into daily_bars_deleted select b.symbol_id,b.date,b.open,b.high,b.low,b.close,b.adj_close,b.volume,b.split_factor,b.adj_factor,b.vol_factor,now(),'sembol hiçbir evrende kalmadı (veri kalitesi elemesi)'
    from daily_bars b where b.symbol_id in (select id from _x);
  delete from samples where symbol_id in (select id from _x);
  delete from fin_q where symbol_id in (select id from _x);
  delete from eps_hist where symbol_id in (select id from _x);
  delete from corp_split_fix where symbol_id in (select id from _x);
  delete from monthly_nv where symbol_id in (select id from _x);
  delete from ms_rank where symbol_id in (select id from _x);
  delete from spike_bars where symbol_id in (select id from _x);
  delete from _dq_queue where symbol_id in (select id from _x);
  delete from jobs where (params->>'symbol_id')::bigint in (select id from _x);
  delete from symbols where id in (select id from _x);
  get diagnostics n = row_count;
  return n;
end $$;


--
-- Name: ds_bilanco_kur(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.ds_bilanco_kur() RETURNS integer
    LANGUAGE plpgsql
    AS $$
declare n int;
begin
  insert into ds_bilanco (permaticker, e, kaynak)
  with gun as materialized (select distinct date d from sh_sep where permaticker = (select permaticker from sh_tickers2 where ticker='AAPL' and not isdelisted limit 1) and date >= '2024-06-01'),
  f as (
    select k.permaticker, (k.kabul at time zone 'America/New_York') t from kazanc_8k k where k.maddeler like '%2.02%' and k.permaticker is not null
    union
    select k.permaticker, (k.kabul at time zone 'America/New_York') t from ds_8k_ek k where k.maddeler like '%2.02%' and k.permaticker is not null
    union
    select t.permaticker, b.kabul from kazanc_bulten_8k b join sh_tickers2 t on t.cik=b.cik where b.maddeler like '%2.02%' and b.kabul >= '2024-06-01' and t.permaticker is not null),
  g as (select f.permaticker, (select min(gun.d) from gun where gun.d >= f.t::date + case when f.t::time >= '16:00' then 1 else 0 end) e from f where f.t >= '2024-06-01')
  select permaticker, e, '8k' from g where e is not null
  on conflict do nothing;
  get diagnostics n = row_count; return n;
end $$;


--
-- Name: ds_gece_p(); Type: PROCEDURE; Schema: public; Owner: -
--

CREATE PROCEDURE public.ds_gece_p()
    LANGUAGE plpgsql
    AS $$
-- tradelab #58: gece işi. Sharadar güncellemesinden sonra cron ile 2 dakikada bir çağrılır; 95 sn sınırlı, iş bitince durur.
declare t0 timestamptz := clock_timestamp(); r record; i int := 0; s jsonb;
begin
  if exists (select 1 from ds_calisma where gun=current_date and sonuc is not null) then return; end if;
  if not exists (select 1 from ds_calisma where gun=current_date) then
    insert into ds_calisma (gun, basla) values (current_date, now());
    insert into ds_kuyruk (permaticker) select distinct permaticker from us_univ where year >= 2024 and tier in ('mid','small','micro') on conflict do nothing;
    commit;
  end if;
  for r in select permaticker from ds_kuyruk where bitti is distinct from current_date order by permaticker loop
    perform ds_hisse_yenile(r.permaticker);
    update ds_kuyruk set bitti=current_date where permaticker=r.permaticker;
    i := i + 1;
    if i % 50 = 0 then commit; end if;
    if clock_timestamp() - t0 > interval '95 seconds' then commit; return; end if;
  end loop;
  commit;
  update ds_calisma set tarama_bitti=now() where gun=current_date; commit;
  perform ds_grup_kur(current_date - 20);
  perform ds_bilanco_kur();
  perform ds_takvim_collect();
  s := ds_sonuc();
  update ds_calisma set sonuc=s where gun=current_date;
  commit;
end $$;


--
-- Name: ds_grup_kur(date); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.ds_grup_kur(p_bas date DEFAULT '2026-01-01'::date) RETURNS integer
    LANGUAGE plpgsql
    AS $$
declare n int;
begin
  insert into ds_grup (tier, d, r, n)
  with m as (select u.permaticker, u.tier, u.rank_date,
               coalesce(lead(u.rank_date) over (partition by u.permaticker order by u.year), '9999-12-31') sonraki_yil, u.cikis, u.year
             from us_univ u),
  yil as (select year, rank_date, lead(rank_date) over (order by year) bit from (select distinct year, rank_date from us_univ) z),
  uye as (select u.permaticker, u.tier, y.rank_date bas, coalesce(y.bit, '9999-12-31') bit, u.cikis
          from us_univ u join yil y on y.year=u.year where coalesce(y.bit,'9999-12-31') > p_bas),
  p as (select s.permaticker, s.date, s.closeadj / lag(s.closeadj) over (partition by s.permaticker order by s.date) - 1 g
        from sh_sep s where s.date >= p_bas - 10 and s.closeadj > 0 and s.permaticker in (select permaticker from uye))
  select x.tier, p.date, avg(p.g), count(*)
  from p join uye x on x.permaticker=p.permaticker and p.date > x.bas and p.date <= x.bit and (x.cikis is null or p.date < x.cikis)
  where p.date >= p_bas and p.g is not null
  group by 1,2
  on conflict (tier, d) do update set r=excluded.r, n=excluded.n;
  get diagnostics n = row_count; return n;
end $$;


--
-- Name: ds_hisse(bigint); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.ds_hisse(v bigint) RETURNS integer
    LANGUAGE plpgsql
    AS $$
-- tradelab #58: TradeLab csd4_fill mantığı (yalnız tarama kısmı), 2025-01-01 sonrası adaylar
declare n int;
begin
  insert into ds_ham (permaticker,d,o,h,l,c,pc,atr,rvol,seviye,n_dip,dipler,ma200,ma200p,cr20,x10,tekrar,c11,ndown,hi252,lo252,hesap)
  with b as materialized (select date, open*closeadj/close o, high*closeadj/close h, low*closeadj/close l, closeadj c, volume vol
       from sh_sep where permaticker = v and close > 0 and closeadj > 0 and date >= '2022-06-01'),
  r as materialized (select *, row_number() over (order by date) rn, lag(c) over (order by date) pc from b),
  r2 as (select *, avg(greatest(h-l, abs(h-pc), abs(l-pc))) over (order by rn rows between 19 preceding and current row) atr20,
        avg(c) over (order by rn rows between 199 preceding and current row) ma200,
        case when c < pc then 1 else 0 end dn from r),
  u as materialized (select *, lag(atr20) over (order by rn) atrp, lag(ma200, 60) over (order by rn) ma200p,
        avg(vol) over (order by rn rows between 20 preceding and 1 preceding) v20,
        min(l) over (order by rn rows between 5 preceding and 1 preceding) lmin_once, min(l) over (order by rn rows between 1 following and 5 following) lmin_sonra,
        max(c) over (order by rn rows between 20 preceding and 1 preceding) / nullif(min(c) over (order by rn rows between 20 preceding and 1 preceding), 0) - 1 cr20,
        lead(date, 10) over (order by rn) x10, lag(c, 11) over (order by rn) c11,
        sum(dn) over (order by rn rows between 10 preceding and 1 preceding) ndown,
        max(c) over (order by rn rows between 252 preceding and 1 preceding) hi252, min(c) over (order by rn rows between 252 preceding and 1 preceding) lo252 from r2),
  piv as materialized (select rn, date, l from u where l < lmin_once and l < lmin_sonra),
  cand as materialized (select * from u where date >= '2024-10-01' and v20 > 0 and vol/v20 >= 2 and atrp > 0 and rn > 270),
  bant as (select c.rn crn, a.rn arn, a.l al, m.rn mrn, m.date mdate, lag(m.rn) over (partition by c.rn, a.rn order by m.rn) prn
           from cand c join piv a on a.rn between c.rn - 250 and c.rn - 6
           join piv m on m.rn between c.rn - 250 and c.rn - 6 and m.l between a.l and a.l + 0.5 * c.atrp),
  kume as (select crn, arn, max(al) seviye, count(*) filter (where prn is null or mrn - prn >= 10) n_dip, array_agg(mdate order by mrn) dipler, min(mrn) ilk_rn
           from bant group by crn, arn),
  uygun as (select k.crn, k.seviye, k.n_dip, k.dipler, c.*,
                   row_number() over (partition by k.crn order by k.seviye desc) sira from kume k join cand c on c.rn = k.crn
            where k.n_dip >= 3 and c.pc > k.seviye and c.l <= k.seviye - c.atrp and c.l >= k.seviye - 3 * c.atrp
              and not exists (select 1 from u x where x.rn >= k.ilk_rn and x.rn < k.crn and x.l < k.seviye)),
  g1 as (select *, lag(crn) over (order by crn) onceki from uygun where sira = 1)
  select v, g.date, g.o, g.h, g.l, g.c, g.pc, g.atrp, g.vol/g.v20, g.seviye, g.n_dip::int, g.dipler, g.ma200, g.ma200p, g.cr20, g.x10,
         coalesce(g.crn - g.onceki <= 20, false), g.c11, g.ndown::int, g.hi252, g.lo252, now()
  from g1 g where g.date >= '2025-01-01'
  on conflict (permaticker, d) do update set o=excluded.o,h=excluded.h,l=excluded.l,c=excluded.c,pc=excluded.pc,atr=excluded.atr,rvol=excluded.rvol,
    seviye=excluded.seviye,n_dip=excluded.n_dip,dipler=excluded.dipler,ma200=excluded.ma200,ma200p=excluded.ma200p,cr20=excluded.cr20,x10=excluded.x10,
    tekrar=excluded.tekrar,c11=excluded.c11,ndown=excluded.ndown,hi252=excluded.hi252,lo252=excluded.lo252,hesap=now();
  get diagnostics n = row_count;
  return n;
end $$;


--
-- Name: ds_hisse_yenile(bigint); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.ds_hisse_yenile(v bigint) RETURNS integer
    LANGUAGE plpgsql
    AS $$
begin
  perform public.yonetim_sil('ds_ham', format('permaticker=%s', v));
  return ds_hisse(v);
end $$;


--
-- Name: ds_sec_collect(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.ds_sec_collect() RETURNS jsonb
    LANGUAGE plpgsql
    AS $$
declare r record; j jsonb; n int := 0; m int;
begin
  for r in select q.cik, q.permaticker, h.status_code, h.content from ds_sec_istek q join net._http_response h on h.id=q.req and h.created >= q.at - interval '2 minutes' where q.durum='gonderildi' loop
    begin
      if r.status_code = 200 and left(r.content,1) = '{' then
        j := r.content::jsonb->'filings'->'recent';
        insert into ds_8k_ek (acc, cik, permaticker, form, dosya_gunu, kabul, maddeler)
        select j->'accessionNumber'->>(i::int-1), r.cik, r.permaticker, f, (j->'filingDate'->>(i::int-1))::date,
               (j->'acceptanceDateTime'->>(i::int-1))::timestamptz, j->'items'->>(i::int-1)
        from jsonb_array_elements_text(j->'form') with ordinality t(f,i)
        where f in ('8-K','8-K/A') and (j->'items'->>(i::int-1)) like '%2.02%' and (j->'filingDate'->>(i::int-1))::date >= '2024-06-01'
        on conflict (acc) do nothing;
        get diagnostics m = row_count; n := n + m;
        update ds_sec_istek set durum='bitti' where cik=r.cik;
      else
        update ds_sec_istek set durum = case when r.status_code in (429,500,502,503) then 'tekrar' else 'hata' end, hata=coalesce(r.status_code::text,'') where cik=r.cik;
      end if;
    exception when others then update ds_sec_istek set durum='hata', hata=left(sqlerrm,150) where cik=r.cik;
    end;
  end loop;
  return jsonb_build_object('yeni', n, 'durum', (select jsonb_object_agg(durum, c) from (select durum, count(*) c from ds_sec_istek group by 1) z));
end $$;


--
-- Name: ds_sec_fire(integer); Type: PROCEDURE; Schema: public; Owner: -
--

CREATE PROCEDURE public.ds_sec_fire(IN p_max integer DEFAULT 400)
    LANGUAGE plpgsql
    AS $$
declare ua text; r record; i int := 0;
begin
  select value into ua from runner_settings where key = 'sec_ua';
  for r in select cik from ds_sec_istek where durum in ('bekliyor','tekrar') order by cik limit p_max loop
    update ds_sec_istek set req = net.http_get('https://data.sec.gov/submissions/CIK'||lpad(r.cik::text,10,'0')||'.json',
        headers := jsonb_build_object('User-Agent', ua), timeout_milliseconds := 30000), at = now(), durum = 'gonderildi', hata = null where cik = r.cik;
    i := i + 1;
    if i % 8 = 0 then commit; perform pg_sleep(1.1); end if;
  end loop;
  commit;
end $$;


--
-- Name: ds_sonuc(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.ds_sonuc() RETURNS jsonb
    LANGUAGE plpgsql
    AS $$
-- tradelab #58: ds_ham → ds_sinyal. Yeni sinyal eklenir; eski satırlar güncellenir, silinmez.
declare n_yeni int; n_gun int; n_fiyat int;
begin
  insert into ds_sinyal (permaticker, gun, ticker, sirket, sektor, grup, seviye, giris, puan, elendi, pespese, atr3, hacim5, toparlama, ust52, endeks, gradual, bilanco_belirsiz, bilanco_10gun)
  select x.permaticker, x.d, t.ticker, t.name, t.sector, x.grp, x.seviye, x.c, x.puan, x.elendi, x.pespese, x.atr3, x.hacim5, coalesce(x.toparlama,false), coalesce(x.ust52,false), x.endeks, x.gradual, x.belirsiz, false
  from ds_hesap x left join sh_tickers2 t on t.permaticker=x.permaticker
  where x.kural and not x.bil and x.bil_veri
  on conflict (permaticker, gun) do nothing;
  get diagnostics n_yeni = row_count;
  update ds_sinyal s set seviye=x.seviye, giris=x.c, puan=x.puan, elendi=x.elendi, pespese=x.pespese, atr3=x.atr3, hacim5=x.hacim5,
     toparlama=coalesce(x.toparlama,false), ust52=coalesce(x.ust52,false), endeks=x.endeks, gradual=x.gradual, bilanco_belirsiz=x.belirsiz,
     bilanco_10gun = s.bilanco_10gun or x.bil, guncellendi=now()
  from ds_hesap x where x.permaticker=s.permaticker and x.d=s.gun;
  get diagnostics n_gun = row_count;
  update ds_sinyal s set
     geri_alma_gun = (select min(k.n) from (select row_number() over (order by p.date) - 1 n, p.closeadj from sh_sep p where p.permaticker=s.permaticker and p.date >= s.gun) k where k.closeadj > s.seviye),
     getiri = (select p.closeadj from sh_sep p where p.permaticker=s.permaticker and p.date >= s.gun order by p.date desc limit 1) / s.giris - 1,
     son_fiyat_gunu = (select max(p.date) from sh_sep p where p.permaticker=s.permaticker and p.date >= s.gun);
  get diagnostics n_fiyat = row_count;
  return jsonb_build_object('yeni', n_yeni, 'guncel', n_gun, 'fiyat', n_fiyat);
end $$;


--
-- Name: ds_takvim_collect(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.ds_takvim_collect() RETURNS integer
    LANGUAGE plpgsql
    AS $_$
-- son başarılı EODHD takvim yanıtı: bugünden sonraki eodhd satırları yenilenir
declare q record; n int := 0;
begin
  select i.id, h.status_code, h.content, h.error_msg into q from ds_istek i join net._http_response h on h.id=i.req and h.created >= i.at - interval '2 minutes'
   where i.tur='eodhd_takvim' and i.durum='gonderildi' order by i.id desc limit 1;
  if q.id is null then return -1; end if;
  if q.status_code = 200 and q.content ~ '^\s*\{' then
    perform public.yonetim_sil('ds_bilanco', $$kaynak='eodhd' and e >= current_date$$);
    insert into ds_bilanco (permaticker, e, kaynak)
    with x as (select split_part(j->>'code','.',1) kod, (j->>'report_date')::date rd, j->>'before_after_market' z
               from jsonb_array_elements((q.content::jsonb)->'earnings') j where j->>'code' like '%.US' and j->>'report_date' is not null),
    p as (select distinct on (x.kod, x.rd) t.permaticker,
            case when x.z ilike 'after%' then (case extract(isodow from x.rd) when 5 then x.rd+3 when 6 then x.rd+2 else x.rd+1 end)
                 else (case extract(isodow from x.rd) when 6 then x.rd+2 when 7 then x.rd+1 else x.rd end) end e
          from x join sh_tickers2 t on t.ticker = x.kod and not t.isdelisted)
    select permaticker, e, 'eodhd' from p where e >= current_date on conflict do nothing;
    get diagnostics n = row_count;
    update ds_istek set durum='bitti', satir=n where id=q.id;
  else
    update ds_istek set durum='hata', hata=coalesce(q.status_code::text,'')||' '||left(coalesce(q.error_msg,q.content,''),150) where id=q.id;
  end if;
  return n;
end $_$;


--
-- Name: ds_takvim_fire(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.ds_takvim_fire() RETURNS bigint
    LANGUAGE plpgsql
    AS $$
declare k text; r bigint;
begin
  select value into k from runner_settings where key='eodhd_api_key';
  r := net.http_get('https://eodhd.com/api/calendar/earnings?fmt=json&from='||current_date||'&to='||(current_date+45)||'&api_token='||k, timeout_milliseconds=>120000);
  insert into ds_istek (tur, req) values ('eodhd_takvim', r);
  return r;
end $$;


--
-- Name: ds_yeniden_hazirla(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.ds_yeniden_hazirla() RETURNS integer
    LANGUAGE plpgsql
    AS $_$
-- tradelab #58: tam yeniden tarama için kuyruğu ve bugünkü çalışma kaydını sıfırlar
declare n int;
begin
  perform public.yonetim_sil('ds_calisma', $$gun=current_date$$);
  update ds_kuyruk set bitti=null where bitti is not null;
  get diagnostics n = row_count; return n;
end $_$;


--
-- Name: enqueue_missing_daily(text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.enqueue_missing_daily(p_exchange text) RETURNS integer
    LANGUAGE sql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
  with x as (
    insert into jobs(kind, params, status)
    select 'daily_bars', jsonb_build_object('symbol_id', s.id), 'bekliyor'
    from symbols s
    left join (select distinct (params->>'symbol_id')::bigint sid from jobs where kind='daily_bars') j on j.sid = s.id
    where s.exchange = p_exchange and s.first_date is null and j.sid is null
    returning 1)
  select count(*)::int from x;
$$;


--
-- Name: enqueue_missing_fund(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.enqueue_missing_fund() RETURNS integer
    LANGUAGE sql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
  with x as (
    insert into jobs(kind, params, status)
    select 'fundamentals', jsonb_build_object('symbol_id', s.id), 'bekliyor'
    from symbols s
    left join (select distinct (params->>'symbol_id')::bigint sid from jobs where kind='fundamentals') j on j.sid = s.id
    where s.type = 'hisse' and s.exchange in ('US','IS') and s.first_date is not null
      and not coalesce((s.extra->>'illiquid')::boolean, false) and j.sid is null
    returning 1)
  select count(*)::int from x;
$$;


--
-- Name: eod_news_step(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.eod_news_step() RETURNS void
    LANGUAGE plpgsql
    AS $$
declare b jsonb;
begin
 select jsonb_agg(jsonb_build_object('key',ev_key,'code',code,'from',"from",'to',"to")) into b from (select * from eod_req where not sent and not exists (select 1 from eod_news_done d where d.ev_key=eod_req.ev_key) limit 20) z;
 if b is null then perform cron.unschedule('eodnews'); return; end if;
 update eod_req set sent=true where ev_key in (select x->>'key' from jsonb_array_elements(b) x);
 perform net.http_post(url:='https://tradelabb.lovable.app/api/public/eod-news', body:=jsonb_build_object('items',b),
  headers:=jsonb_build_object('Content-Type','application/json','Authorization','Bearer '||(select trim(both '"' from value::text) from runner_settings where key='runner_token')), timeout_milliseconds:=120000);
end $$;


--
-- Name: eodhd_reserve(integer, integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.eodhd_reserve(n integer, cap integer DEFAULT NULL::integer) RETURNS boolean
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
DECLARE k text := 'eodhd_calls:' || to_char(now() AT TIME ZONE 'UTC', 'YYYY-MM-DD'); cur int; lim int;
BEGIN
  lim := coalesce(cap, (select value::int from runner_settings where key = 'eodhd_daily_cap'), 60000);
  INSERT INTO runner_settings(key, value) VALUES (k, '0') ON CONFLICT (key) DO NOTHING;
  SELECT value::int INTO cur FROM runner_settings WHERE key = k FOR UPDATE;
  IF cur + n > lim THEN RETURN false; END IF;
  UPDATE runner_settings SET value = (cur + n)::text, updated_at = now() WHERE key = k;
  RETURN true;
END $$;


--
-- Name: eps_tick(integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.eps_tick(batch integer DEFAULT 10) RETURNS text
    LANGUAGE plpgsql
    SET statement_timeout TO '0'
    AS $_$
declare r record; k text; ck text := 'eodhd_calls:'||to_char(now() at time zone 'utc','YYYY-MM-DD'); used int; cap int; resp record; j jsonb; nn int; sent int:=0; got int:=0;
begin
  -- topla
  for r in select * from eps_q where status='gonderildi' loop
    select status_code, content, timed_out, error_msg into resp from net._http_response where id=r.req_id;
    if not found then
      if r.done_at < now()-interval '5 minutes' then update eps_q set status='bekliyor', req_id=null where symbol_id=r.symbol_id; end if;
      continue;
    end if;
    if resp.status_code=200 then
      begin j := resp.content::jsonb; exception when others then j := null; end;
      if j is null or jsonb_typeof(j)<>'object' then
        update eps_q set status='bos', n=0, err=left(resp.content,200), done_at=now() where symbol_id=r.symbol_id;
      else
        insert into eps_hist(symbol_id,period,report_date,timing,eps_actual,eps_estimate,surprise_pct)
        select r.symbol_id, (v->>'date')::date, nullif(v->>'reportDate','')::date, v->>'beforeAfterMarket',
               nullif(v->>'epsActual','')::float8, nullif(v->>'epsEstimate','')::float8, nullif(v->>'surprisePercent','')::float8
        from jsonb_each(j) e(kk,v) where jsonb_typeof(v)='object' and v->>'date' ~ '^\d{4}-\d{2}-\d{2}$'
        on conflict (symbol_id,period) do nothing;
        get diagnostics nn = row_count;
        update eps_q set status='tamam', n=nn, done_at=now() where symbol_id=r.symbol_id;
      end if; got:=got+1;
    elsif resp.status_code in (429) or resp.status_code>=500 or resp.timed_out then
      update eps_q set status='bekliyor', req_id=null, err=coalesce(resp.error_msg,resp.status_code::text) where symbol_id=r.symbol_id;
    else
      update eps_q set status='hata', err=coalesce(resp.status_code::text,'')||' '||left(coalesce(resp.content,resp.error_msg,''),150), done_at=now() where symbol_id=r.symbol_id;
    end if;
  end loop;
  -- gönder
  select value into k from runner_settings where key='eodhd_api_key';
  select coalesce((select value::int from runner_settings where key=ck),0) into used;
  select value::int into cap from runner_settings where key='eodhd_daily_cap';
  for r in select * from eps_q where status='bekliyor' order by symbol_id limit batch loop
    exit when used+10 > cap;
    update eps_q set status='gonderildi', done_at=now(), req_id = net.http_get(
      'https://eodhd.com/api/fundamentals/'||r.code||'.US?filter=Earnings::History&fmt=json&api_token='||k, timeout_milliseconds:=60000)
    where symbol_id=r.symbol_id;
    used:=used+10; sent:=sent+1;
  end loop;
  insert into runner_settings(key,value,updated_at) values (ck, used::text, now()) on conflict (key) do update set value=excluded.value, updated_at=now();
  return 'gonderilen '||sent||', toplanan '||got;
end $_$;


--
-- Name: eu_ad_norm(text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.eu_ad_norm(t text) RETURNS text
    LANGUAGE sql IMMUTABLE
    AS $$
  select btrim(regexp_replace(regexp_replace(lower(coalesce(t,'')),
    '\m(plc|p\.l\.c|ag|se|sa|s\.a|nv|n\.v|inc|corp|corporation|co|company|ltd|limited|spa|s\.p\.a|ab|publ|asa|oyj|a/s|kgaa|gmbh|holding|holdings|group|grupo|the|class|cl|a|b|ser|series|reg|registered|shares|ord|ordinary)\M', ' ', 'g'),
    '[^a-z0-9]+', ' ', 'g'))
$$;


--
-- Name: eu_adj_hepsi(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.eu_adj_hepsi() RETURNS jsonb
    LANGUAGE plpgsql
    AS $$
declare r record; n int := 0; e int := 0;
begin
  for r in select id from public.symbols where market in ('UK hisse','Avrupa hisse') and first_date is not null loop
    begin perform public.adj_compute(r.id); n := n + 1;
    exception when others then e := e + 1;
      insert into public.veri_log(kapsam, symbol_id, sorun, islem, durum) values ('EU', r.id, 'adj_compute hata', left(sqlerrm,200), 'acik');
    end;
  end loop;
  return jsonb_build_object('ok', n, 'hata', e);
end $$;


--
-- Name: eu_adj_hepsi_p(); Type: PROCEDURE; Schema: public; Owner: -
--

CREATE PROCEDURE public.eu_adj_hepsi_p()
    LANGUAGE plpgsql
    AS $$
declare r record; n int := 0; t0 timestamptz := clock_timestamp();
begin
  perform set_config('statement_timeout', '0', false);
  for r in select id from public.symbols where market in ('UK hisse','Avrupa hisse') and first_date is not null
           and not coalesce((extra->>'adj_tamam')::boolean, false) order by id loop
    begin perform public.adj_compute(r.id);
      update public.symbols set extra = extra || '{"adj_tamam":true}' where id = r.id;
    exception when others then
      insert into public.veri_log(kapsam, symbol_id, sorun, islem, durum) values ('EU', r.id, 'adj_compute hata', left(sqlerrm,200), 'acik');
    end;
    n := n + 1;
    exit when clock_timestamp() - t0 > interval '95 seconds';
    if n % 100 = 0 then commit; end if;
  end loop;
  commit;
end $$;


--
-- Name: eu_buyukluk_kur(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.eu_buyukluk_kur() RETURNS integer
    LANGUAGE plpgsql
    AS $_$
declare y int; n int := 0; m int;
begin
  perform set_config('statement_timeout','0',true);
  for y in 2000 .. extract(year from current_date)::int loop
    insert into public.eu_buyukluk(yil, symbol_id, tarih, kapanis, para, kapanis_usd, pay, pay_tarihi, piyasa_degeri_usd, nom_hacim20_usd, evren)
    select y, s.id, b.date, b.close, s.currency, b.close * fx.k, case when pc.c between 0.001 and 1000 then sh.pay * pc.c end, sh.d,
           case when pc.c between 0.001 and 1000 and b.close * fx.k * sh.pay * pc.c < 1e12
                and not (b.close * fx.k * sh.pay * pc.c > 1e9 and coalesce(h.nom,0) * fx.k < 1e-5 * b.close * fx.k * sh.pay * pc.c) then b.close * fx.k * sh.pay * pc.c end, h.nom * fx.k,
           coalesce((s.extra->>'evren')::boolean, true)
    from public.symbols s
    join lateral (select date, close, coalesce(split_factor,1) sf from public.daily_bars where symbol_id = s.id and date <= make_date(y,5,31) and date >= make_date(y,5,21) order by date desc limit 1) b on true
    join lateral (select case s.currency
                   when 'EUR' then (select close from public.daily_bars where symbol_id=71285 and date <= b.date order by date desc limit 1)
                   when 'GBX' then (select close from public.daily_bars where symbol_id=106155 and date <= b.date order by date desc limit 1) / 100
                   when 'GBP' then (select close from public.daily_bars where symbol_id=106155 and date <= b.date order by date desc limit 1)
                   when 'CHF' then 1 / (select close from public.daily_bars where symbol_id=106156 and date <= b.date order by date desc limit 1)
                   when 'SEK' then 1 / (select close from public.daily_bars where symbol_id=106157 and date <= b.date order by date desc limit 1)
                   when 'USD' then 1 end k) fx on true
    left join lateral (select avg(x.close * x.volume * coalesce(x.vol_factor,1) * coalesce(x.split_factor,1)) nom
                       from (select close, volume, vol_factor, split_factor from public.daily_bars where symbol_id = s.id and date <= b.date order by date desc limit 20) x) h on true
    left join lateral (select (v->>'dateFormatted')::date d, (v->>'shares')::float8 pay
                       from public.eu_aday a cross join lateral jsonb_each(coalesce(a.fund->'outstandingShares'->'quarterly', '{}'::jsonb)) j(k, v)
                       where a.ticker = s.extra->>'eodhd' and v->>'dateFormatted' ~ '^\d{4}-\d{2}-\d{2}$' and (v->>'shares')::float8 > 0
                         and (v->>'dateFormatted')::date <= b.date and (v->>'dateFormatted')::date >= b.date - 550
                       order by 1 desc limit 1) sh on true
    left join lateral (select public.eu_pay_carpan(s.id, b.date) c) pc on true
    where s.market in ('UK hisse','Avrupa hisse')
    on conflict (yil, symbol_id) do update set tarih=excluded.tarih, kapanis=excluded.kapanis, para=excluded.para, kapanis_usd=excluded.kapanis_usd,
      pay=excluded.pay, pay_tarihi=excluded.pay_tarihi, piyasa_degeri_usd=excluded.piyasa_degeri_usd, nom_hacim20_usd=excluded.nom_hacim20_usd, evren=excluded.evren;
    get diagnostics m = row_count; n := n + m;
  end loop;
  return n;
end $_$;


--
-- Name: eu_evren_kur(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.eu_evren_kur() RETURNS jsonb
    LANGUAGE plpgsql
    AS $_$
-- tradelab#56: eu_aday adaylarından nihai evren. karar = 'al' ya da 'cikar' (neden yazılır). Veri silmez.
-- Sınıf (A/B pay) tekrarı fiyat indikten sonra nominal hacimle ayrıca ayıklanır.
begin
  update public.eu_aday a set karar = 'al', neden = case when a.neden = 'ek_yabanci_isin_ana' then a.neden end,
    isin = coalesce(a.isin, nullif(a.fund->>'General::ISIN','NA'));
  -- 1) EODHD türü adi hisse değil
  update public.eu_aday set karar='cikar', neden='tur: '||(fund->>'General::Type')
   where fund ? 'General::Type' and fund->>'General::Type' <> 'Common Stock';
  -- 2) adi hisse olmayan kotasyonlar (imtiyazlı, tahvil, varant, ikinci işlem hattı)
  update public.eu_aday set karar='cikar', neden='adi_hisse_degil'
   where karar='al' and (ad ~* '(\m\d+(\.\d+)? ?%|\mCULS\M|\mWAR\d*\M|Warrant|\mLINIE\M|Genuss|\mPfd\M|\mPref|\mConv(ertible)?\M|\mBonds?\M|\mNotes?\M|\mTO ?\d+\M|\mBTA\M|\mRights?\M)'
                         or kod ~ '-(TO|BTA|BTU|TR|UR|IL)\d*$');
  -- 3) yatırım ortaklığı / fon / REIT / SPAC
  update public.eu_aday set karar='cikar', neden='fon_reit_spac'
   where karar='al' and (
     coalesce(fund->>'General::Industry','') ~* 'REIT' or coalesce(fund->>'General::GicIndustry','') ~* 'Real Estate Investment Trust'
     or fund->>'General::Industry' = 'Shell Companies'
     or ad ~* '(SOCIMI|SICAV|\mSIIQ\M|\mREIT\M|\mVCT\M|Venture Capital Trust|Acquisition Corp|Acquisition Co\M|Acquisition Company|\mSPAC\M)' or (ad ~* '\mFunds?\M' and ad !~* '(Management|Holdings|Group)')
     or (ad_fon_benzeri and ad !~* '(Management|Holdings|Group)' and (coalesce(fund->>'General::Industry','NA') in ('NA','','Asset Management','Capital Markets','Other') or fund->>'General::Industry' ~* 'Asset Management|Closed-End'))
     or (borsa='LSE' and fund->>'General::Industry' ~* 'Asset Management|Closed-End'
         and ad ~* '(Trust|Fund|Investment|Investors|Income|Ventures|Opportunit|Emerging|Smaller|Equity|Global|Asia|Europe|Japan|China|India|Frontier|Growth|Private Equity)'
         and ad !~* '(Management|Holdings|Group)'));
  -- 4) ISIN ülkesi ana borsa ülkesi değil (ek_yabanci_isin_ana olanlar: ISIN ülkesinin kendi borsası bizde yok, en uygun borsa seçildi)
  update public.eu_aday a set karar='cikar', neden='isin_yabanci'
   where karar='al' and coalesce(neden,'') <> 'ek_yabanci_isin_ana' and isin is not null and not (left(isin,2) = any (case borsa
     when 'LSE' then '{GB,JE,GG,IM,IE,BM,KY,VG,CY,MT,GI,LU,CW,PA}'::text[]
     when 'XETRA' then '{DE,LU,IE,JE,GG,BM,KY,VG,CY,MT,LI}'::text[] when 'PA' then '{FR,LU,IE,JE,GG,BM,KY,VG,CY,MT,MC}'::text[]
     when 'AS' then '{NL,LU,IE,JE,GG,BM,KY,VG,CY,MT,CW}'::text[] when 'MI' then '{IT,LU,IE,JE,GG,BM,KY,VG,CY,MT}'::text[]
     when 'MC' then '{ES,LU,IE,JE,GG,BM,KY,VG,CY,MT}'::text[] when 'SW' then '{CH,LI,LU,IE,JE,GG,BM,KY,VG,CY,MT}'::text[]
     else '{SE,LU,IE,JE,GG,BM,KY,VG,CY,MT}'::text[] end));
  -- 5) ISIN'siz: şirket türü eki başka ülkeye ait (Inc, Corp, plc, S.p.A, N.V., AB, ASA, Oyj, A/S, AG, GmbH, KGaA, Ltd)
  update public.eu_aday set karar='cikar', neden='yabanci_sirket_turu'
   where karar='al' and isin is null and (
        ad ~* '(\mInc\M|\mCorp(oration)?\M|\mIncorporated\M|\mLLC\M|\mASA\M|\mOyj\M|\mA/S\M)'
     or (borsa <> 'LSE' and ad ~* '\m(plc|p\.l\.c)\M')
     or (borsa not in ('LSE','SW') and ad ~* '\m(Ltd|Limited)\M')
     or (borsa <> 'MI' and ad ~* '\m(S\.?p\.?A)\M')
     or (borsa not in ('AS','PA') and ad ~* '\mN\.?V\M')
     or (borsa <> 'ST' and ad ~* '\m(AB|publ)\M')
     or (borsa not in ('XETRA','SW') and ad ~* '\m(AG|GmbH|KGaA|Aktiengesellschaft)\M'));
  -- 6) ISIN'siz: aynı adlı ISIN'li başka bir kotasyon ya da ABD şirketi var (aynı borsadaki eski/ikinci hat dahil)
  with e as materialized (select distinct borsa, ticker, public.eu_ad_norm(ad) n from public.eu_aday where isin is not null
                          union select distinct 'US', null, public.eu_ad_norm(name) from public.sh_tickers2),
       a2 as materialized (select ticker, borsa, public.eu_ad_norm(ad) n from public.eu_aday where karar='al' and isin is null),
       h as (select distinct a2.ticker from a2 join e on e.n = a2.n where length(a2.n) >= 4)
  update public.eu_aday a set karar='cikar', neden='ikinci_kotasyon_ad' from h where a.ticker = h.ticker;
  -- 7) aynı ISIN: aktif olan, yoksa ilk
  update public.eu_aday a set karar='cikar', neden='isin_tekrar'
   where karar='al' and isin is not null and exists (select 1 from public.eu_aday b where b.karar='al' and b.isin=a.isin and b.ticker<>a.ticker
     and ((b.durum_liste='a' and a.durum_liste='d') or (b.durum_liste=a.durum_liste and b.ticker < a.ticker)));
  return (select jsonb_object_agg(k, c) from (select case when karar='al' then 'al' else neden end k, count(*) c from public.eu_aday group by 1) x);
end $_$;


--
-- Name: eu_fund_collect(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.eu_fund_collect() RETURNS jsonb
    LANGUAGE plpgsql
    AS $$
declare r record; n_ok int := 0; n_err int := 0;
begin
  for r in select a.ticker, h.status_code, h.content, h.error_msg, h.timed_out from public.eu_aday a
           join net._http_response h on h.id = a.req_id and h.created >= a.fired_at - interval '2 minutes'
           where a.durum = 'gonderildi' loop
    begin
      if r.status_code = 200 and r.content ~ '^\s*\{' then
        update public.eu_aday set fund = r.content::jsonb, durum='bitti', alindi=now() where ticker=r.ticker; n_ok := n_ok+1;
      else
        update public.eu_aday set durum = case when r.status_code in (429,500,502,503,504) or r.timed_out then 'tekrar' else 'hata' end,
          hata = coalesce(r.status_code::text,'')||' '||left(coalesce(r.error_msg, r.content,''),120) where ticker=r.ticker; n_err := n_err+1;
      end if;
    exception when others then update public.eu_aday set durum='hata', hata=left(sqlerrm,150) where ticker=r.ticker; n_err := n_err+1;
    end;
  end loop;
  -- 30 dakikadır yanıtı gelmeyen istek yeniden sıraya alınır
  update public.eu_aday a set durum='tekrar' where a.durum='gonderildi' and a.fired_at < now() - interval '30 minutes'
    and not exists (select 1 from net._http_response h where h.id=a.req_id);
  return jsonb_build_object('ok', n_ok, 'hata', n_err,
    'kalan', (select count(*) from public.eu_aday where durum in ('bekliyor','tekrar','gonderildi')),
    'bitti', (select count(*) from public.eu_aday where durum='bitti'));
end $$;


--
-- Name: eu_fund_fire(integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.eu_fund_fire(p_n integer DEFAULT 100) RETURNS integer
    LANGUAGE plpgsql
    AS $$
-- Kart tradelab#56: Avrupa adaylarının EODHD fundamentals isteğini gönderir (hisse başı 10 çağrı). Geçici iş.
declare k text; n int := 0; r record;
begin
  select value into k from public.runner_settings where key='eodhd_api_key';
  for r in select ticker from public.eu_aday where durum in ('bekliyor','tekrar') order by ticker limit p_n loop
    update public.eu_aday set req_id = net.http_get('https://eodhd.com/api/fundamentals/'||r.ticker
      ||'?filter=General::Code,General::Name,General::ISIN,General::CountryISO,General::Type,General::Sector,General::Industry,General::GicSector,General::GicIndustry,General::CurrencyCode,General::IPODate,General::IsDelisted,Earnings::History,outstandingShares&fmt=json&api_token='||k,
      timeout_milliseconds => 60000),
      fired_at = now(), durum = 'gonderildi', hata = null
    where ticker = r.ticker;
    n := n + 1;
  end loop;
  return n;
end $$;


--
-- Name: eu_hacim_yeniden(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.eu_hacim_yeniden() RETURNS void
    LANGUAGE plpgsql
    AS $$
begin
  perform eu_qa_hacim_kur();
  perform eu_buyukluk_kur();
end $$;


--
-- Name: eu_pay_carpan(bigint, date); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.eu_pay_carpan(p_sid bigint, p_d date) RETURNS double precision
    LANGUAGE sql STABLE
    AS $$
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
$$;


--
-- Name: eu_px_collect(integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.eu_px_collect(p_max integer DEFAULT 300) RETURNS jsonb
    LANGUAGE plpgsql
    AS $_$
-- tradelab#56: gelen yanıtları daily_bars / corp_splits / corp_divs'e yazar (yalnız yeni satır; mevcut veriye dokunmaz).
declare r record; b jsonb; m int; n_ok int := 0; n_err int := 0; bugun date := current_date;
begin
  for r in select f.symbol_id, f.kind, f.req_id, h.status_code, h.content, h.timed_out, h.error_msg
           from public.eu_fetch f join net._http_response h on h.id = f.req_id and h.created >= f.fired_at - interval '2 minutes'
           where f.durum = 'gonderildi' limit p_max loop
    begin
      if r.status_code = 200 and r.content ~ '^\s*\[' then
        b := r.content::jsonb; m := 0;
        if r.kind = 'eod' then
          insert into public.daily_bars(symbol_id, date, open, high, low, close, adj_close, volume, split_factor, adj_factor, vol_factor)
          select r.symbol_id, (x->>'date')::date, (x->>'open')::float8, (x->>'high')::float8, (x->>'low')::float8, (x->>'close')::float8,
                 (x->>'adjusted_close')::float8, round(coalesce((x->>'volume')::numeric,0))::bigint, 1, 1, 1
          from jsonb_array_elements(b) x
          where x->>'date' ~ '^\d{4}-\d{2}-\d{2}$' and (x->>'date')::date <= bugun and extract(isodow from (x->>'date')::date) < 6
            and (x->>'close')::float8 > 0
          on conflict (symbol_id, date) do nothing;
          get diagnostics m = row_count;
          update public.symbols s set first_date = x.f, last_date = x.l
            from (select min(date) f, max(date) l from public.daily_bars where symbol_id = r.symbol_id) x where s.id = r.symbol_id;
        elsif r.kind = 'splits' then
          insert into public.corp_splits(symbol_id, date, ratio, factor, kind, vol_raw)
          select r.symbol_id, (e->>'date')::date, e->>'split',
                 split_part(e->>'split','/',1)::float8 / nullif(split_part(e->>'split','/',2)::float8,0), public.split_kind(e->>'split'), false
          from jsonb_array_elements(b) e
          where e->>'date' ~ '^\d{4}-\d{2}-\d{2}$' and e->>'split' ~ '^[0-9.]+/[0-9.]+$'
            and split_part(e->>'split','/',1)::float8 > 0 and split_part(e->>'split','/',2)::float8 > 0
          on conflict (symbol_id, date) do nothing;
          get diagnostics m = row_count;
        else
          insert into public.corp_divs(symbol_id, date, value, adj_value, currency, pay_date)
          select r.symbol_id, (e->>'date')::date, coalesce((e->>'unadjustedValue')::float8, (e->>'value')::float8), (e->>'value')::float8, e->>'currency',
                 case when e->>'paymentDate' ~ '^\d{4}-\d{2}-\d{2}$' then (e->>'paymentDate')::date end
          from jsonb_array_elements(b) e
          where e->>'date' ~ '^\d{4}-\d{2}-\d{2}$' and coalesce((e->>'value')::float8, 0) > 0
          on conflict (symbol_id, date) do nothing;
          get diagnostics m = row_count;
        end if;
        update public.eu_fetch set durum = 'bitti', n = m where symbol_id = r.symbol_id and kind = r.kind;
        update net._http_response set content = null where id = r.req_id;  -- işlenen ham yanıt yer kaplamasın
        n_ok := n_ok + 1;
      else
        update public.eu_fetch set durum = case when r.status_code in (429,500,502,503,504) or r.timed_out then 'tekrar' else 'hata' end,
          err = coalesce(r.status_code::text,'')||' '||left(coalesce(r.error_msg, r.content, ''),120)
          where symbol_id = r.symbol_id and kind = r.kind;
        n_err := n_err + 1;
      end if;
    exception when others then
      update public.eu_fetch set durum = 'hata', err = left(sqlerrm, 150) where symbol_id = r.symbol_id and kind = r.kind;
      n_err := n_err + 1;
    end;
  end loop;
  update public.eu_fetch f set durum = 'tekrar' where f.durum = 'gonderildi' and f.fired_at < now() - interval '30 minutes'
    and not exists (select 1 from net._http_response h where h.id = f.req_id);
  return jsonb_build_object('ok', n_ok, 'hata', n_err,
    'kalan', (select count(*) from public.eu_fetch where durum in ('bekliyor','tekrar','gonderildi')));
end $_$;


--
-- Name: eu_px_fire(integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.eu_px_fire(p_n integer DEFAULT 120) RETURNS integer
    LANGUAGE plpgsql
    AS $$
-- tradelab#56: kuyruktan p_n istek gönderir (eod / splits / divs, 2000-01-01'den). Hisse başı 1 çağrı.
declare k text; r record; n int := 0; u text;
begin
  select value into k from public.runner_settings where key='eodhd_api_key';
  for r in select f.symbol_id, f.kind, s.code, s.exchange from public.eu_fetch f join public.symbols s on s.id=f.symbol_id
           where f.durum in ('bekliyor','tekrar') order by (f.kind='eod') desc, f.symbol_id limit p_n loop
    u := format('https://eodhd.com/api/%s/%s.%s?from=2000-01-01&fmt=json&api_token=%s',
                case r.kind when 'eod' then 'eod' when 'splits' then 'splits' else 'div' end, r.code, r.exchange, k);
    update public.eu_fetch set req_id = net.http_get(url := u, timeout_milliseconds := 120000), fired_at = now(), durum = 'gonderildi', err = null
      where symbol_id = r.symbol_id and kind = r.kind;
    n := n + 1;
  end loop;
  return n;
end $$;


--
-- Name: eu_qa_duz_tara(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.eu_qa_duz_tara() RETURNS integer
    LANGUAGE plpgsql
    AS $$
declare n int;
begin
  insert into public.eu_qa_sicrama(symbol_id, date, pc, c, oran, tur)
  select symbol_id, date, pa, a, a/pa, 'duz'
  from (select b.symbol_id, b.date, b.close*b.adj_factor a, lag(b.close*b.adj_factor) over (partition by b.symbol_id order by b.date) pa
        from public.daily_bars b join public.symbols s on s.id=b.symbol_id
        where s.market in ('UK hisse','Avrupa hisse') and coalesce((s.extra->>'evren')::boolean, true)) x
  where pa > 0 and (a/pa > 1.5 or a/pa < 0.5);
  get diagnostics n = row_count; return n;
end $$;


--
-- Name: eu_qa_endeks_kur(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.eu_qa_endeks_kur() RETURNS integer
    LANGUAGE plpgsql
    AS $$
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
end $$;


--
-- Name: eu_qa_gun_kur(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.eu_qa_gun_kur() RETURNS integer
    LANGUAGE plpgsql
    AS $$
declare n int;
begin
  insert into public.eu_qa_gun select s.exchange, b.date, count(*), count(*) filter (where coalesce(b.volume,0)=0)
  from public.daily_bars b join public.symbols s on s.id=b.symbol_id where s.market in ('UK hisse','Avrupa hisse')
  group by 1,2 on conflict (exchange, date) do update set n=excluded.n, n_sifir=excluded.n_sifir;
  get diagnostics n = row_count; return n;
end $$;


--
-- Name: eu_qa_hacim_kur(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.eu_qa_hacim_kur() RETURNS void
    LANGUAGE plpgsql
    AS $$
begin
  insert into eu_qa_hacim_sym (symbol_id, exchange, yil, para, nom_yerel, gun)
  select s.id, s.exchange, extract(year from b.date)::int, s.currency,
         sum(b.close*b.volume*coalesce(b.vol_factor,1)*coalesce(b.split_factor,1) / case when s.currency='GBX' then 100 else 1 end), count(*)
  from symbols s join daily_bars b on b.symbol_id=s.id
  where s.exchange in ('LSE','XETRA','PA','AS','MI','MC','SW','ST') and coalesce((s.extra->>'evren')::boolean,false)
    and b.date >= '2000-01-01' and b.date < '2026-01-01'
  group by 1,2,3,4
  on conflict (symbol_id,yil) do update set para=excluded.para, nom_yerel=excluded.nom_yerel, gun=excluded.gun;
end $$;


--
-- Name: eu_qa_ham_tara(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.eu_qa_ham_tara() RETURNS integer
    LANGUAGE plpgsql
    AS $$
declare n int;
begin
  insert into public.eu_qa_sicrama(symbol_id, date, pc, c, oran, tur)
  select symbol_id, date, pc, close, close/pc, 'ham'
  from (select b.symbol_id, b.date, b.close, lag(b.close) over (partition by b.symbol_id order by b.date) pc
        from public.daily_bars b join public.symbols s on s.id=b.symbol_id where s.market in ('UK hisse','Avrupa hisse')) x
  where pc > 0 and (close/pc > 1.5 or close/pc < 1/1.5);
  get diagnostics n = row_count; return n;
end $$;


--
-- Name: eu_qa_nom_sicrama_kur(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.eu_qa_nom_sicrama_kur() RETURNS void
    LANGUAGE plpgsql
    AS $$
begin
insert into eu_qa_nom_sicrama
select c.symbol_id, c.date, c.kind, c.factor,
 (select percentile_cont(0.5) within group (order by x) from (select close*volume*coalesce(split_factor,1)*coalesce(vol_factor,1) x from daily_bars where symbol_id=c.symbol_id and date<c.date and volume>0 order by date desc limit 20) b),
 (select percentile_cont(0.5) within group (order by x) from (select close*volume*coalesce(split_factor,1)*coalesce(vol_factor,1) x from daily_bars where symbol_id=c.symbol_id and date>=c.date and volume>0 order by date limit 20) b)
from corp_splits c join symbols s on s.id=c.symbol_id
where s.exchange in ('LSE','XETRA','PA','AS','MI','MC','SW','ST')
on conflict (symbol_id,date) do update set kind=excluded.kind, factor=excluded.factor, nom_once=excluded.nom_once, nom_sonra=excluded.nom_sonra;
end $$;


--
-- Name: eu_qa_rapor(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.eu_qa_rapor() RETURNS integer
    LANGUAGE plpgsql
    AS $$
begin
  insert into public.eu_qa_yil
  select s.exchange, extract(year from b.date)::int, count(distinct b.symbol_id), count(*)
  from public.daily_bars b join public.symbols s on s.id=b.symbol_id
  where s.market in ('UK hisse','Avrupa hisse') and coalesce((s.extra->>'evren')::boolean, true)
  group by 1,2 on conflict (exchange, yil) do update set hisse=excluded.hisse, satir=excluded.satir;
  insert into public.eu_qa_getiri
  select symbol_id, y, max(a) filter (where rl=1) / nullif(max(a) filter (where rf=1),0) - 1, percentile_cont(0.5) within group (order by nom)
  from (select b.symbol_id, extract(year from b.date)::int y, b.close*b.adj_factor a, b.close*b.volume*coalesce(b.vol_factor,1)*coalesce(b.split_factor,1) nom,
               row_number() over (partition by b.symbol_id, extract(year from b.date) order by b.date) rf,
               row_number() over (partition by b.symbol_id, extract(year from b.date) order by b.date desc) rl
        from public.daily_bars b join public.symbols s on s.id=b.symbol_id
        where s.market in ('UK hisse','Avrupa hisse') and coalesce((s.extra->>'evren')::boolean, true)) x
  group by 1,2 on conflict (symbol_id, yil) do update set getiri=excluded.getiri, nom_med=excluded.nom_med;
  return 1;
end $$;


--
-- Name: eu_qa_sinif_kur(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.eu_qa_sinif_kur() RETURNS integer
    LANGUAGE plpgsql
    AS $$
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
end $$;


--
-- Name: eu_sicrama_onar(bigint); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.eu_sicrama_onar(p_sid bigint) RETURNS integer
    LANGUAGE plpgsql
    AS $$
declare d date[]; c float8[]; n int; i int := 2; j int; s int; r float8; ex text; k float8; adet int := 0; it int := 0;
begin
  select exchange into ex from public.symbols where id = p_sid;
  loop
    it := it + 1; exit when it > 60;
    select array_agg(date order by date), array_agg(close order by date) into d, c from public.daily_bars where symbol_id = p_sid and close > 0;
    n := coalesce(array_length(d,1),0);
    -- sıradaki ×100 sıçramayı bul
    s := 0;
    while i <= n loop
      r := ln(c[i]/c[i-1]);
      if abs(r - ln(100)) < 0.25 then s := 1; exit; elsif abs(r + ln(100)) < 0.25 then s := -1; exit; end if;
      i := i + 1;
    end loop;
    exit when s = 0;
    -- split ile açıklanıyor mu (±5 gün)
    if exists (select 1 from public.corp_splits x where x.symbol_id = p_sid and x.factor > 0 and abs(x.date - d[i]) <= 7
               and abs(ln(c[i]/c[i-1]) + ln(x.factor)) < 0.35) then
      i := i + 1; continue;
    end if;
    -- 15 bar içinde geri dönüş
    j := null;
    for m in i+1 .. least(n, i+15) loop
      if abs(ln(c[m]/c[m-1]) + s*ln(100)) < 0.25 then j := m; exit; end if;
    end loop;
    if j is not null then
      k := power(100, -s);
      update public.daily_bars set open=open*k, high=high*k, low=low*k, close=close*k, adj_close=adj_close*k
        where symbol_id = p_sid and date >= d[i] and date < d[j];
      insert into public.eu_onar_log(symbol_id, d1, d2, tur, carpan) values (p_sid, d[i], d[j-1], 'kisa_sicrama', k);
    elsif ex = 'LSE' then
      k := power(100, s);
      update public.daily_bars set open=open*k, high=high*k, low=low*k, close=close*k, adj_close=adj_close*k
        where symbol_id = p_sid and date < d[i];
      insert into public.eu_onar_log(symbol_id, d1, d2, tur, carpan) values (p_sid, d[1], d[i-1], 'birim_degisimi', k);
    else
      insert into public.corp_fix(symbol_id, date, factor, kaynak) values (p_sid, d[i], power(100, -s), 'tradelab#56 otomatik: ham fiyatta x100 sıçrama, EODHD split listesinde yok')
        on conflict do nothing;
      insert into public.eu_onar_log(symbol_id, d1, d2, tur, carpan) values (p_sid, d[i], d[i], 'eksik_split', power(100, -s));
      i := i + 1;
    end if;
    adet := adet + 1;
  end loop;
  return adet;
end $$;


--
-- Name: eu_sicrama_onar_hepsi(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.eu_sicrama_onar_hepsi() RETURNS jsonb
    LANGUAGE plpgsql
    AS $$
declare r record; n int := 0; t int := 0;
begin
  for r in select distinct symbol_id from public.eu_qa_sicrama where abs(abs(ln(oran)) - ln(100)) < 0.25 loop
    t := t + public.eu_sicrama_onar(r.symbol_id); n := n + 1;
  end loop;
  return jsonb_build_object('hisse', n, 'onarim', t);
end $$;


--
-- Name: eu_split_duzelt_calis(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.eu_split_duzelt_calis() RETURNS integer
    LANGUAGE plpgsql
    AS $$
declare r record; n int:=0; begin
 for r in select distinct symbol_id from eu_yer_tutucu_sil loop perform adj_compute(r.symbol_id); n:=n+1; end loop;
 return n; end $$;


--
-- Name: evds_collect(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.evds_collect() RETURNS jsonb
    LANGUAGE plpgsql
    SET statement_timeout TO '0'
    AS $_$
declare r record; res jsonb := '{}'; v_n int;
begin
  for r in select q.series_code sc, q.bas, q.at, h.status_code, h.content from evds_istek q
           left join net._http_response h on h.id = q.req and h.created >= q.at - interval '2 minutes'
           where q.durum = 'gonderildi' order by q.series_code, q.bas loop
    if r.status_code = 200 and r.content like '{%"items"%' then
      with e as (select x from jsonb_array_elements((r.content::jsonb)->'items') x),
      v as (select case when x->>'Tarih' ~ '^\d{2}-\d{2}-\d{4}$' then to_date(x->>'Tarih', 'DD-MM-YYYY')
                        when x->>'Tarih' ~ '^\d{4}-\d{1,2}$' then to_date(x->>'Tarih'||'-01', 'YYYY-MM-DD') end d,
                   nullif(x->>replace(r.sc, '.', '_'), '')::numeric val from e)
      insert into macro_series(series_code, date, value)
      select r.sc, d, val from v where d is not null and val is not null
      on conflict (series_code, date) do update set value = excluded.value where macro_series.value is distinct from excluded.value;
      get diagnostics v_n = row_count;
      update evds_istek set durum = 'ok', n = v_n where series_code = r.sc and bas = r.bas;
      res := res || jsonb_build_object(r.sc, coalesce((res->>r.sc)::int, 0) + v_n);
    elsif r.status_code is null and r.at > now() - interval '10 minutes' then
      null;
    else
      update evds_istek set durum = 'hata '||coalesce(r.status_code::text, 'yanıtsız')||' '||left(coalesce(r.content,''), 100) where series_code = r.sc and bas = r.bas;
      res := res || jsonb_build_object(r.sc||' '||r.bas, 'hata '||coalesce(r.status_code::text, 'yanıtsız'));
    end if;
  end loop;
  if exists (select 1 from jsonb_each(res) where value::text <> '0') then
    insert into veri_log(kapsam, sorun, kanit, islem, gerekce, durum)
    values ('TR', 'EVDS yenilemesi (USDTRY, TÜFE)', res, 'macro_series upsert', 'gece işi', 'tamam');
  end if;
  return res;
end $_$;


--
-- Name: evds_fire(date); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.evds_fire(p_bas date DEFAULT NULL::date) RETURNS integer
    LANGUAGE plpgsql
    AS $$
declare v_key text; r record; n int := 0; d0 date; d date;
begin
  select value into v_key from runner_settings where key = 'evds_api_key';
  update evds_istek set durum = 'eski' where durum in ('ok') ;
  for r in select i.series_code sc from macro_series_info i where i.source like '%EVDS%' loop
    select coalesce(p_bas, max(m.date) - 90, date '2010-01-01') into d0 from macro_series m where m.series_code = r.sc;
    d := d0;
    while d <= current_date loop
      insert into evds_istek(series_code, bas, req, at, durum)
      values (r.sc, d, net.http_get('https://evds3.tcmb.gov.tr/igmevdsms-dis/series='||r.sc||'&startDate='||to_char(d,'DD-MM-YYYY')||'&endDate='||to_char(least(d + 899, current_date),'DD-MM-YYYY')||'&type=json',
              headers := jsonb_build_object('key', v_key), timeout_milliseconds := 120000), now(), 'gonderildi')
      on conflict (series_code, bas) do update set req = excluded.req, at = excluded.at, durum = 'gonderildi', n = null;
      n := n + 1;
      d := d + 900;
    end loop;
  end loop;
  return n;
end $$;


--
-- Name: ew_chunk(integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.ew_chunk(y integer) RETURNS integer
    LANGUAGE plpgsql
    AS $$
begin
insert into ew_res
with dd as (select * from ew_dates where extract(year from d)=y),
m as (select dd.*, p.symbol_id from dd join sp500_periods p on dd.d>=p.date_from and dd.d<=coalesce(p.date_to,'9999-12-31')),
r as (select m.d, b0.adj_close a0, b1.adj_close a21, b2.adj_close a63, b3.adj_close a126 from m
  join daily_bars b0 on b0.symbol_id=m.symbol_id and b0.date=m.d
  left join daily_bars b1 on b1.symbol_id=m.symbol_id and b1.date=m.d21
  left join daily_bars b2 on b2.symbol_id=m.symbol_id and b2.date=m.d63
  left join daily_bars b3 on b3.symbol_id=m.symbol_id and b3.date=m.d126)
select d, avg(a21/a0-1), avg(a63/a0-1), avg(a126/a0-1), count(*) from r group by d
on conflict (d) do update set b21=excluded.b21, b63=excluded.b63, b126=excluded.b126, n=excluded.n;
return y; end $$;


--
-- Name: ew_fwd_build(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.ew_fwd_build() RETURNS integer
    LANGUAGE plpgsql
    SET statement_timeout TO '0'
    AS $$
begin
drop table if exists sp_cal; drop table if exists ew_fwd;
create table sp_cal as select date d, row_number() over (order by date) i from daily_bars where symbol_id=50666 and date>='2003-01-01';
create table ew_fwd as
with e as (select distinct entry_d d from t78),
ec as (select e.d, c.i from e join sp_cal c on c.d=e.d),
h as (select ec.d, (select d from sp_cal where i=ec.i+20) d21, (select d from sp_cal where i=ec.i+62) d63, (select d from sp_cal where i=ec.i+125) d126 from ec),
m as (select h.*, p.symbol_id from h join sp500_periods p on h.d>=p.date_from and h.d<=coalesce(p.date_to,'9999-12-31')),
r as (select m.d, b0.adj_close a0,
  (select q.adj_close from daily_bars q where q.symbol_id=m.symbol_id and q.date<=m.d21 order by q.date desc limit 1) a21,
  (select q.adj_close from daily_bars q where q.symbol_id=m.symbol_id and q.date<=m.d63 order by q.date desc limit 1) a63,
  (select q.adj_close from daily_bars q where q.symbol_id=m.symbol_id and q.date<=m.d126 order by q.date desc limit 1) a126, m.d21, m.d63, m.d126
  from m join daily_bars b0 on b0.symbol_id=m.symbol_id and b0.date=m.d)
select d, avg(a21/a0-1) filter (where d21 is not null) b21, avg(a63/a0-1) filter (where d63 is not null) b63, avg(a126/a0-1) filter (where d126 is not null) b126 from r group by d;
return (select count(*) from ew_fwd); end $$;


--
-- Name: exclude_symbol(bigint, text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.exclude_symbol(p_symbol bigint, p_reason text) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
begin
  delete from daily_bars where symbol_id=p_symbol;
  delete from corp_divs where symbol_id=p_symbol;
  delete from corp_splits where symbol_id=p_symbol;
  delete from dq_flags where symbol_id=p_symbol;
  delete from symbol_stats where symbol_id=p_symbol;
  delete from sp500_periods where symbol_id=p_symbol;
  delete from load_batches where symbol_id=p_symbol;
  update symbols set extra = coalesce(extra,'{}'::jsonb) || jsonb_build_object('dislandi', p_reason || ' (' || current_date || ')') where id=p_symbol;
end $$;


--
-- Name: ext_scan(integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.ext_scan(p_year integer) RETURNS integer
    LANGUAGE plpgsql
    SET statement_timeout TO '0'
    AS $$
declare n int; nd date;
begin
  select min(rank_date) into nd from universe_ms2 where year = p_year + 1;
  delete from ext_ret e using universe_ms2 u where u.year=p_year and e.symbol_id=u.symbol_id and e.date > u.rank_date and e.date <= coalesce(nd, u.rank_date + 400);
  insert into ext_ret
  select x.symbol_id, x.date, x.tier, x.r, x.r_next, x.close, x.pc, x.vr,
    case when x.r_next is not null and abs(ln((1+x.r)*(1+x.r_next))) < 0.15 then 'iğne' else 'kalıcı' end
  from (
    select b.symbol_id, b.date, u.tier, b.close,
      lag(b.close) over w pc,
      b.adj_close / nullif(lag(b.adj_close) over w,0) - 1 r,
      lead(b.adj_close) over w / nullif(b.adj_close,0) - 1 r_next,
      b.volume::float8 / nullif(avg(b.volume) over (partition by b.symbol_id order by b.date rows between 21 preceding and 1 preceding),0) vr
    from universe_ms2 u join daily_bars b on b.symbol_id=u.symbol_id and b.date > u.rank_date - 40 and b.date <= least(coalesce(nd, u.rank_date+400), coalesce(u.cikis, '9999-12-31'))
    where u.year = p_year
    window w as (partition by b.symbol_id order by b.date)) x
  join universe_ms2 u2 on u2.year=p_year and u2.symbol_id=x.symbol_id and x.date > u2.rank_date
  where x.r > 1 or x.r < -0.5
  on conflict do nothing;
  get diagnostics n = row_count; return n;
end $$;


--
-- Name: ext_tick(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.ext_tick() RETURNS integer
    LANGUAGE plpgsql
    SET statement_timeout TO '0'
    AS $$
declare r record; k int;
begin
  select year into r from ext_q where not done order by year limit 1 for update skip locked;
  if r.year is null then perform cron.unschedule(jobname) from cron.job where jobname like 'ext-q%'; return 0; end if;
  begin k := ext_scan(r.year); update ext_q set done=true, n=k where year=r.year;
  exception when others then update ext_q set done=true, err=left(sqlerrm,200) where year=r.year; end;
  return 1;
end $$;


--
-- Name: f8(text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.f8(t text) RETURNS double precision
    LANGUAGE sql IMMUTABLE
    AS $_$ select case when t ~ '^-?[0-9.]+(e[-+]?[0-9]+)?$' then t::float8 end $_$;


--
-- Name: fin_copy(bigint, bigint, date); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.fin_copy(p_src bigint, p_dst bigint, p_to date) RETURNS integer
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare n int;
begin
  insert into fin_q select p_dst, q.freq, q.period, q.filing_date, q.filing_src, q.currency, q.revenue, q.gross_profit, q.op_income, q.ebitda, q.net_income, q.total_assets, q.total_liab, q.equity, q.cash, q.total_debt, q.shares_bs, q.cfo, q.capex, q.fcf
    from fin_q q where q.symbol_id=p_src and q.period < p_to on conflict (symbol_id,freq,period) do update set filing_date=excluded.filing_date, filing_src=excluded.filing_src, revenue=excluded.revenue, net_income=excluded.net_income, total_assets=excluded.total_assets, equity=excluded.equity, cfo=excluded.cfo;
  get diagnostics n = row_count;
  insert into eps_hist select p_dst, e.period, e.report_date, e.timing, e.eps_actual, e.eps_estimate, e.surprise_pct from eps_hist e where e.symbol_id=p_src and e.period < p_to on conflict do nothing;
  insert into shares_history select p_dst, h.date, h.shares from shares_history h where h.symbol_id=p_src and h.date < p_to on conflict do nothing;
  insert into fund_snapshot(symbol_id, sector, industry, gic_sector, gic_industry, is_delisted, cik, isin, cusip, fiscal_year_end, name, loaded_at)
    select p_dst, f.sector, f.industry, f.gic_sector, f.gic_industry, true, f.cik, f.isin, f.cusip, f.fiscal_year_end, f.name, now() from fund_snapshot f where f.symbol_id=p_src
    on conflict (symbol_id) do update set cik=coalesce(fund_snapshot.cik, excluded.cik);
  update symbols set extra = extra || jsonb_build_object('bilanco_kaynagi', (select code from symbols where id=p_src)) where id=p_dst;
  return n;
end $$;


--
-- Name: fix_av_tick(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.fix_av_tick() RETURNS integer
    LANGUAGE plpgsql
    AS $$
declare r record; n int := 0;
begin
  for r in select q.symbol_id, q.av_code, h.content from fix_av_q q join net._http_response h on h.id=q.req where q.status='gonderildi' loop
    if r.content like '%Time Series (Daily)%' then
      if not exists (select 1 from fix_av_bars where symbol_id=r.symbol_id) then
        insert into fix_av_bars(symbol_id,date,close,adj,split,divd)
        select r.symbol_id, e.key::date, (e.value->>'4. close')::float8, (e.value->>'5. adjusted close')::float8, (e.value->>'8. split coefficient')::float8, (e.value->>'7. dividend amount')::float8
        from jsonb_each((r.content::jsonb)->'Time Series (Daily)') e where e.key::date >= '2000-01-01';
      end if;
      update fix_av_q set status='ok' where symbol_id=r.symbol_id;
    elsif r.content ilike '%burst%' or r.content ilike '%rate limit%' then
      update fix_av_q set req=null, status='bekliyor' where symbol_id=r.symbol_id;
    else
      update fix_av_q set status=left(r.content,150) where symbol_id=r.symbol_id;
    end if;
  end loop;
  for r in select symbol_id, av_code from fix_av_q where req is null order by code limit 1 loop
    update fix_av_q set req=net.http_get('https://www.alphavantage.co/query?function=TIME_SERIES_DAILY_ADJUSTED&outputsize=full&symbol='||r.av_code||'&apikey='||(select value from runner_settings where key='av_key'), timeout_milliseconds:=60000), status='gonderildi' where symbol_id=r.symbol_id;
    n := n+1;
  end loop;
  if not exists (select 1 from fix_av_q where status in ('gonderildi','bekliyor') or req is null) then perform cron.unschedule('fix-av'); end if;
  return n;
end $$;


--
-- Name: fix_tick(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.fix_tick() RETURNS integer
    LANGUAGE plpgsql
    AS $$
declare r record; n int := 0; t0 timestamptz := clock_timestamp();
begin
  for r in select symbol_id from fix_q where not done limit 40 for update skip locked loop
    exit when clock_timestamp() - t0 > interval '75 seconds';
    begin perform adj_compute(r.symbol_id); update fix_q set done=true where symbol_id=r.symbol_id;
    exception when others then update fix_q set done=true, err=left(sqlerrm,200) where symbol_id=r.symbol_id; end;
    n := n+1;
  end loop;
  return n;
end $$;


--
-- Name: fiyat_ek_collect(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.fiyat_ek_collect() RETURNS jsonb
    LANGUAGE plpgsql
    AS $$
-- Yalnız yeni gün eklenir (bugün ve hafta sonu hariç); geçmiş kapanış üzerine yazılmaz, fark veri_log'a.
-- ETF temettüsü: kaynak oranı (adjusted_close/close) değişince geçmiş adj_factor/adj_close aynı k ile çarpılır.
declare r record; v_rows jsonb; v_son date; v_min date; v_k float8; v_kd float8; v_n int; v_top int := 0; v_hata int := 0; v_fnull boolean;
begin
  for r in select i.*, h.status_code st, h.content c, h.error_msg em from public.fiyat_ek_istek i
           join net._http_response h on h.id=i.req and h.created >= i.at - interval '2 minutes' where i.durum='gonderildi' loop
    if r.st is distinct from 200 or left(r.c,2) <> '[{' then
      update public.fiyat_ek_istek set durum='hata', hata=coalesce(r.st::text,'')||' '||left(coalesce(r.em,r.c,''),150) where symbol_id=r.symbol_id;
      v_hata := v_hata+1; continue;
    end if;
    select jsonb_agg(x) into v_rows from jsonb_array_elements(r.c::jsonb) x
      where (x->>'date')::date < current_date and extract(isodow from (x->>'date')::date) < 6 and (x->>'close')::float8 > 0;
    select max(date) into v_son from public.daily_bars where symbol_id=r.symbol_id;
    v_fnull := (select adj_factor is null from public.daily_bars where symbol_id=r.symbol_id and date=v_son);

    if r.exchange='US' then
      select min(q.d), (array_agg(q.k order by q.d))[1], max(abs(q.k-1)) into v_min, v_k, v_kd from (
        select b.date d, ((x->>'adjusted_close')::float8/(x->>'close')::float8)/coalesce(b.adj_factor, b.adj_close/b.close) k
        from jsonb_array_elements(v_rows) x join public.daily_bars b on b.symbol_id=r.symbol_id and b.date=(x->>'date')::date) q;
      if v_k is null or v_kd > 0.2 then
        update public.fiyat_ek_istek set durum='kontrol', hata='oran değişimi '||coalesce(v_kd::text,'ölçülemedi')||' (split?)' where symbol_id=r.symbol_id;
        insert into public.veri_log(at,kapsam,code,symbol_id,sorun,kanit,islem,durum) values(now(),'US ETF',r.code,r.symbol_id,'Düzeltme oranı büyük değişti (split olabilir)',jsonb_build_object('k',v_k,'max_sapma',v_kd),'Güncelleme durduruldu','kontrol');
        v_hata := v_hata+1; continue;
      end if;
      if v_kd > 0.00005 then
        update public.daily_bars b set adj_factor=b.adj_factor*v_k, adj_close=b.adj_close*v_k where b.symbol_id=r.symbol_id and b.date < v_min;
        update public.daily_bars b set adj_factor=case when b.adj_factor is null then null else (x->>'adjusted_close')::float8/(x->>'close')::float8 end,
               adj_close=b.close*(x->>'adjusted_close')::float8/(x->>'close')::float8
          from jsonb_array_elements(v_rows) x where b.symbol_id=r.symbol_id and b.date=(x->>'date')::date;
        insert into public.veri_log(at,kapsam,code,symbol_id,date,sorun,kanit,islem,gerekce,durum) values(now(),'US ETF',r.code,r.symbol_id,v_min,'Temettü: düzeltme oranı değişti',jsonb_build_object('k',v_k),'Geçmiş adj_factor/adj_close k ile çarpıldı','gece işi','tamam');
      end if;
    end if;

    insert into public.veri_log(at,kapsam,code,symbol_id,date,sorun,kanit,islem,gerekce,durum)
    select now(),'daily_bars ek',r.code,r.symbol_id,b.date,'EODHD geçmiş kapanış kayıttan farklı',jsonb_build_object('kayit',b.close,'eodhd',(x->>'close')::float8),'Üzerine yazılmadı','gece işi','kontrol'
    from jsonb_array_elements(v_rows) x join public.daily_bars b on b.symbol_id=r.symbol_id and b.date=(x->>'date')::date
    where abs(b.close/(x->>'close')::float8-1) > 0.002
      and not exists (select 1 from public.veri_log l where l.kapsam='daily_bars ek' and l.symbol_id=r.symbol_id and l.date=b.date);

    insert into public.daily_bars(symbol_id,date,open,high,low,close,adj_close,volume,split_factor,adj_factor,vol_factor)
    select r.symbol_id,(x->>'date')::date,(x->>'open')::float8,(x->>'high')::float8,(x->>'low')::float8,(x->>'close')::float8,
      case when r.exchange='US' then (x->>'adjusted_close')::float8 else (x->>'close')::float8 end,
      coalesce((x->>'volume')::numeric,0)::bigint,
      case when v_fnull then null else 1 end,
      case when v_fnull then null when r.exchange='US' then (x->>'adjusted_close')::float8/(x->>'close')::float8 else 1 end,
      case when v_fnull then null else 1 end
    from jsonb_array_elements(v_rows) x where (x->>'date')::date > v_son
    on conflict (symbol_id,date) do nothing;
    get diagnostics v_n = row_count;

    if r.exchange='FOREX' and v_n > 0 then
      insert into public.veri_log(at,kapsam,code,symbol_id,date,sorun,kanit,islem,gerekce,durum)
      select now(),'FX',r.code,r.symbol_id,q.date,'Tek günde %4 üstü hareket (kontrol edilecek)',jsonb_build_object('onceki',q.o,'kapanis',q.close),'Satır eklendi','gece işi','kontrol'
      from (select b.date,b.close,lag(b.close) over(order by b.date) o from public.daily_bars b where b.symbol_id=r.symbol_id and b.date>=v_son) q
      where q.date>v_son and abs(q.close/q.o-1)>0.04;
    end if;
    update public.symbols s set last_date=(select max(date) from public.daily_bars b where b.symbol_id=r.symbol_id) where s.id=r.symbol_id;
    update public.fiyat_ek_istek set durum='bitti', yeni=v_n where symbol_id=r.symbol_id;
    v_top := v_top+v_n;
  end loop;
  return jsonb_build_object('yeni',v_top,'sorun',v_hata);
end $$;


--
-- Name: fiyat_ek_fire(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.fiyat_ek_fire() RETURNS integer
    LANGUAGE plpgsql
    AS $$
declare r record; v_key text; v_id bigint; v_n int := 0;
begin
  select value into v_key from public.runner_settings where key='eodhd_api_key';
  for r in select i.symbol_id, i.code, i.exchange, (select max(b.date) from public.daily_bars b where b.symbol_id=i.symbol_id) son from public.fiyat_ek_istek i loop
    v_id := net.http_get('https://eodhd.com/api/eod/'||r.code||'.'||r.exchange||'?from='||(least(r.son,current_date)-30)||'&fmt=json&api_token='||v_key, timeout_milliseconds := 60000);
    update public.fiyat_ek_istek set req=v_id, at=now(), durum='gonderildi', yeni=null, hata=null where symbol_id=r.symbol_id;
    v_n := v_n+1;
  end loop;
  return v_n;
end $$;


--
-- Name: fpc(numeric); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.fpc(v numeric) RETURNS text
    LANGUAGE sql IMMUTABLE
    AS $$ select case when v<0 then '−' else '' end||'%'||replace(abs(v)::text,'.',',') $$;


--
-- Name: frames_tick(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.frames_tick() RETURNS integer
    LANGUAGE plpgsql
    SET statement_timeout TO '0'
    AS $$
declare n int; r record;
begin
  for r in select f.*, x.content::jsonb j from sec_frames_q f join net._http_response x on x.id=f.rid where not f.done and x.status_code in (200,404) loop
    if r.j ? 'data' then
      insert into sec_master select (e->>'cik')::bigint, r.y, r.q, r.kind, e->>'entityName', (e->>'val')::numeric, (e->>'end')::date from jsonb_array_elements(r.j->'data') e on conflict do nothing;
    end if;
    update sec_frames_q set done=true where y=r.y and q=r.q and kind=r.kind;
  end loop;
  update sec_frames_q f set rid=net.http_get(f.url, headers:='{"User-Agent":"<GIZLI>"}'::jsonb, timeout_milliseconds:=60000)
  where (y,q,kind) in (select f2.y,f2.q,f2.kind from sec_frames_q f2 left join net._http_response x on x.id=f2.rid where not f2.done and (f2.rid is null or x.status_code in (429,500,502,503)) limit 3);
  get diagnostics n=row_count;
  if n=0 and not exists (select 1 from sec_frames_q where not done) then perform cron.unschedule('frames'); end if;
  return n;
end $$;


--
-- Name: frozen_open_cleanup(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.frozen_open_cleanup() RETURNS integer
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
-- Çöp veri kuralı "donmuş açılış" (Efe onayı 2026-11-04): açılış ≥4 gün üst üste aynı ve = en yüksek; yalnız S&P üyeliği dışındaki günler silinir.
declare n int;
begin
  with b as (select b.symbol_id, b.date, b.open, b.high, lag(b.open) over (partition by b.symbol_id order by b.date) po
             from daily_bars b join symbols s on s.id=b.symbol_id where s.exchange='US'),
  r as (select symbol_id, date, coalesce(open=po and open=high, false) st from b),
  g as (select symbol_id, date, st, sum((not st)::int) over (partition by symbol_id order by date) grp from r),
  runs as (select symbol_id, grp from g where st group by symbol_id, grp having count(*)>=4),
  days as (select g.symbol_id, g.date from g join runs using (symbol_id, grp) where g.st
           and not exists (select 1 from sp500_periods p where p.symbol_id=g.symbol_id and g.date between p.date_from and coalesce(p.date_to,'2099-01-01')))
  delete from daily_bars d using days where d.symbol_id=days.symbol_id and d.date=days.date;
  get diagnostics n = row_count;
  insert into data_loads(table_name, source, row_count) values ('daily_bars','frozen_open_cleanup (Efe onayı 2026-11-04)', n);
  insert into runner_settings(key,value) values ('frozen_done', n::text) on conflict (key) do update set value=excluded.value;
  return n;
end $$;


--
-- Name: fsh(numeric); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.fsh(v numeric) RETURNS text
    LANGUAGE sql IMMUTABLE
    AS $$ select case when v<0 then '−' else '' end||replace(abs(round(v,2))::text,'.',',') $$;


--
-- Name: ga_build(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.ga_build() RETURNS void
    LANGUAGE plpgsql
    SET statement_timeout TO '0'
    AS $$
begin
 insert into ga_ev
 select r.id, r.tier, r.symbol_id, r.d0, (x.o0 - x.cprev)/nullif(x.atr,0), x.atr
 from rv_ev r
 cross join lateral (
   with b as (select date, open*adj_close/close o, high*adj_close/close h, low*adj_close/close l, adj_close c
              from daily_bars where symbol_id=r.symbol_id and date<=r.d0 and close>0 and adj_close>0 order by date desc limit 22),
   b2 as (select *, lead(c) over (order by date desc) cp from b)
   select (select o from b2 where date=r.d0) o0,
          (select cp from b2 where date=r.d0) cprev,
          (select avg(greatest(h,cp)-least(l,cp)) from b2 where date<r.d0 and cp is not null) atr,
          (select count(*) from b2 where date<r.d0 and cp is not null) nb) x
 where r.symbol_id in (select symbol_id from rv_ev where tier='micro') and x.nb>=15
 on conflict do nothing;
 insert into runner_settings(key,value,updated_at) values('ga_build_done',now()::text,now()) on conflict (key) do update set value=excluded.value, updated_at=now();
end $$;


--
-- Name: ga_finish(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.ga_finish() RETURNS void
    LANGUAGE plpgsql
    SET statement_timeout TO '0'
    AS $$
declare r record; n int; lim int; h int; kd text; x int;
begin
 update ga_ev g set relgap = g.gap_atr / nullif(z.med,0), nprev = z.np
 from (select g1.id, (select percentile_cont(.5) within group (order by abs(p.gap_atr)) from (select gap_atr from ga_ev p where p.symbol_id=g1.symbol_id and p.d0<g1.d0 and p.d0>=g1.d0-500 and p.gap_atr is not null order by p.d0 desc limit 4) p) med,
              (select count(*) from (select 1 from ga_ev p where p.symbol_id=g1.symbol_id and p.d0<g1.d0 and p.d0>=g1.d0-500 and p.gap_atr is not null limit 4) q) np
       from ga_ev g1 where g1.tier='micro') z where z.id=g.id;
 for r in
  select c.id, c.d0, c.symbol_id, c.gap, c.rvol, g.relgap, u.cikis, b.ds
  from rv_ev c join ga_ev g on g.id=c.id join pead_ev e on e.id=c.id join universe_ms2 u on u.year=e.year and u.symbol_id=e.symbol_id
  cross join lateral (select array_agg(date order by date) ds from (select date from daily_bars x where x.symbol_id=c.symbol_id and x.date>=c.d0 and x.date<=c.d0+150 and x.close>0 and x.adj_close>0 order by date limit 70) z) b
  where c.tier='micro' and c.d0>='2013-07-01' and c.nprev>=2 and c.rvol is not null and g.nprev>=2 and g.relgap is not null
    and not exists (select 1 from ms_exclude_y m where m.year=e.year and m.symbol_id=e.symbol_id)
 loop
  n := coalesce(array_length(r.ds,1),0);
  if n < 4 or r.ds[1] <> r.d0 then continue; end if;
  lim := n; if r.cikis is not null then lim := coalesce((select max(i) from generate_subscripts(r.ds,1) i where r.ds[i]<=r.cikis),0); end if;
  if lim < 4 then continue; end if;
  foreach kd in array array['g2','g1','gx'] loop
   if kd='g2' and not (r.gap>0 and r.relgap>=2) then continue; end if;
   if kd='g1' and not (r.gap>0 and r.relgap<2) then continue; end if;
   if kd='gx' and not (r.gap>0 and r.relgap>=2 and r.rvol>=2) then continue; end if;
   foreach h in array array[20,60] loop
    if kd='gx' and h=20 then continue; end if;
    x := least(3+h, lim);
    insert into orb_tr values ('micro', r.id, r.symbol_id, 'L', kd, h, r.ds[3], r.ds[x], false);
   end loop;
  end loop;
 end loop;
 perform orb_sim('micro','L','g2',60,0.01);
 perform orb_sim('micro','L','g1',60,0.01);
 perform orb_sim('micro','L','g2',20,0.01);
 perform orb_sim('micro','L','g1',20,0.01);
 perform orb_sim('micro','L','gx',60,0.01);
 insert into runner_settings(key,value,updated_at) values('ga_finish_done',now()::text,now()) on conflict (key) do update set value=excluded.value, updated_at=now();
end $$;


--
-- Name: ga_finish2(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.ga_finish2() RETURNS void
    LANGUAGE plpgsql
    SET statement_timeout TO '0'
    AS $$
declare r record; n int; lim int; h int; kd text; x int;
begin
 for r in
  select c.id, c.d0, c.symbol_id, c.gap, c.rvol, g.relgap, g.gap_atr, u.cikis, b.ds
  from rv_ev c join ga_ev g on g.id=c.id join pead_ev e on e.id=c.id join universe_ms2 u on u.year=e.year and u.symbol_id=e.symbol_id
  cross join lateral (select array_agg(date order by date) ds from (select date from daily_bars x where x.symbol_id=c.symbol_id and x.date>=c.d0 and x.date<=c.d0+150 and x.close>0 and x.adj_close>0 order by date limit 70) z) b
  where c.tier='micro' and c.d0>='2013-07-01' and c.nprev>=2 and c.rvol is not null and g.nprev>=2 and g.relgap is not null and g.gap_atr>=1
    and not exists (select 1 from ms_exclude_y m where m.year=e.year and m.symbol_id=e.symbol_id)
 loop
  n := coalesce(array_length(r.ds,1),0);
  if n < 4 or r.ds[1] <> r.d0 then continue; end if;
  lim := n; if r.cikis is not null then lim := coalesce((select max(i) from generate_subscripts(r.ds,1) i where r.ds[i]<=r.cikis),0); end if;
  if lim < 4 then continue; end if;
  foreach kd in array array['h2','h1','hx'] loop
   if kd='h2' and not (r.relgap>=2) then continue; end if;
   if kd='h1' and not (r.relgap<2) then continue; end if;
   if kd='hx' and not (r.relgap>=2 and r.rvol>=2) then continue; end if;
   foreach h in array array[20,60] loop
    if kd='hx' and h=20 then continue; end if;
    x := least(3+h, lim);
    insert into orb_tr values ('micro', r.id, r.symbol_id, 'L', kd, h, r.ds[3], r.ds[x], false);
   end loop;
  end loop;
 end loop;
 perform orb_sim('micro','L','h2',60,0.01);
 perform orb_sim('micro','L','h1',60,0.01);
 perform orb_sim('micro','L','h2',20,0.01);
 perform orb_sim('micro','L','h1',20,0.01);
 perform orb_sim('micro','L','hx',60,0.01);
 insert into runner_settings(key,value,updated_at) values('ga_finish2_done',now()::text,now()) on conflict (key) do update set value=excluded.value, updated_at=now();
end $$;


--
-- Name: ga_finish3(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.ga_finish3() RETURNS void
    LANGUAGE plpgsql
    SET statement_timeout TO '0'
    AS $$
declare r record; n int; lim int; h int; kd text; x int;
begin
 for r in
  select c.id, c.d0, c.symbol_id, g.gap_atr, u.cikis, b.ds
  from rv_ev c join ga_ev g on g.id=c.id join pead_ev e on e.id=c.id join universe_ms2 u on u.year=e.year and u.symbol_id=e.symbol_id
  cross join lateral (select array_agg(date order by date) ds from (select date from daily_bars x where x.symbol_id=c.symbol_id and x.date>=c.d0 and x.date<=c.d0+150 and x.close>0 and x.adj_close>0 order by date limit 70) z) b
  where c.tier='micro' and c.d0>='2013-07-01' and c.nprev>=2 and c.rvol is not null and g.gap_atr>0
    and not exists (select 1 from ms_exclude_y m where m.year=e.year and m.symbol_id=e.symbol_id)
 loop
  n := coalesce(array_length(r.ds,1),0);
  if n < 4 or r.ds[1] <> r.d0 then continue; end if;
  lim := n; if r.cikis is not null then lim := coalesce((select max(i) from generate_subscripts(r.ds,1) i where r.ds[i]<=r.cikis),0); end if;
  if lim < 4 then continue; end if;
  foreach kd in array array['a2','a0','b1','b2','b3'] loop
   if kd='a2' and not (r.gap_atr>=2) then continue; end if;
   if kd='a0' and not (r.gap_atr<1) then continue; end if;
   if kd='b1' and not (r.gap_atr>=1 and r.gap_atr<2) then continue; end if;
   if kd='b2' and not (r.gap_atr>=2 and r.gap_atr<3) then continue; end if;
   if kd='b3' and not (r.gap_atr>=3) then continue; end if;
   foreach h in array array[20,60] loop
    if kd in ('b1','b2','b3') and h=20 then continue; end if;
    x := least(3+h, lim);
    insert into orb_tr values ('micro', r.id, r.symbol_id, 'L', kd, h, r.ds[3], r.ds[x], false);
   end loop;
  end loop;
 end loop;
 perform orb_sim('micro','L','a2',60,0.01);
 perform orb_sim('micro','L','a0',60,0.01);
 perform orb_sim('micro','L','a2',20,0.01);
 perform orb_sim('micro','L','a0',20,0.01);
 perform orb_sim('micro','L','b1',60,0.01);
 perform orb_sim('micro','L','b2',60,0.01);
 perform orb_sim('micro','L','b3',60,0.01);
 insert into runner_settings(key,value,updated_at) values('ga_finish3_done',now()::text,now()) on conflict (key) do update set value=excluded.value, updated_at=now();
end $$;


--
-- Name: ga_finish_guard(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.ga_finish_guard() RETURNS void
    LANGUAGE plpgsql
    SET statement_timeout TO '0'
    AS $$
begin
 if exists (select 1 from ga_q where not done) then return; end if;
 perform cron.unschedule('ga_finish_guard');
 perform ga_finish();
end $$;


--
-- Name: ga_finish_s(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.ga_finish_s() RETURNS void
    LANGUAGE plpgsql
    SET statement_timeout TO '0'
    AS $$
declare r record; n int; lim int; kd text; x int;
begin
 for r in
  select c.id, c.d0, c.symbol_id, g.gap_atr, u.cikis, b.ds
  from rv_ev c join ga_ev g on g.id=c.id join pead_ev e on e.id=c.id join universe_ms2 u on u.year=e.year and u.symbol_id=e.symbol_id
  cross join lateral (select array_agg(date order by date) ds from (select date from daily_bars x where x.symbol_id=c.symbol_id and x.date>=c.d0 and x.date<=c.d0+150 and x.close>0 and x.adj_close>0 order by date limit 70) z) b
  where c.tier='small' and c.d0>='2013-07-01' and c.nprev>=2 and c.rvol is not null and g.gap_atr>0
    and not exists (select 1 from ms_exclude_y m where m.year=e.year and m.symbol_id=e.symbol_id)
 loop
  n := coalesce(array_length(r.ds,1),0);
  if n < 4 or r.ds[1] <> r.d0 then continue; end if;
  lim := n; if r.cikis is not null then lim := coalesce((select max(i) from generate_subscripts(r.ds,1) i where r.ds[i]<=r.cikis),0); end if;
  if lim < 4 then continue; end if;
  kd := case when r.gap_atr<1 then 'c0' when r.gap_atr<2 then 'c1' else 'c2' end;
  x := least(3+60, lim);
  insert into orb_tr values ('small', r.id, r.symbol_id, 'L', kd, 60, r.ds[3], r.ds[x], false);
 end loop;
 perform orb_sim('small','L','c1',60,0.005);
 perform orb_sim('small','L','c0',60,0.005);
 perform orb_sim('small','L','c2',60,0.005);
 perform orb_sim('small','L','ru',60,0.005);
 insert into runner_settings(key,value,updated_at) values('ga_small_done',now()::text,now()) on conflict (key) do update set value=excluded.value, updated_at=now();
end $$;


--
-- Name: ga_tick(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.ga_tick() RETURNS void
    LANGUAGE plpgsql
    SET statement_timeout TO '0'
    AS $$
declare yy int;
begin
 select y into yy from ga_q where not done order by y limit 1;
 if yy is null then perform cron.unschedule('ga_tick');
   insert into runner_settings(key,value,updated_at) values('ga_build_done',now()::text,now()) on conflict (key) do update set value=excluded.value, updated_at=now();
   return; end if;
 insert into ga_ev
 select r.id, r.tier, r.symbol_id, r.d0, (x.o0 - x.cprev)/nullif(x.atr,0), x.atr
 from rv_ev r
 cross join lateral (
   select max(o) filter (where rn=1) o0, max(cp) filter (where rn=1) cprev,
          avg(greatest(h,cp)-least(l,cp)) filter (where rn>1 and cp is not null) atr,
          count(*) filter (where rn>1 and cp is not null) nb
   from (select o,h,l, lead(c) over (order by date desc) cp, row_number() over (order by date desc) rn
         from (select date, open*adj_close/close o, high*adj_close/close h, low*adj_close/close l, adj_close c
               from daily_bars where symbol_id=r.symbol_id and date<=r.d0 and close>0 and adj_close>0 order by date desc limit 22) b) b2) x
 where extract(year from r.d0)=yy and r.symbol_id in (select symbol_id from rv_ev where tier='micro') and x.nb>=15
 on conflict do nothing;
 update ga_q set done=true where y=yy;
end $$;


--
-- Name: ga_tick2(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.ga_tick2() RETURNS void
    LANGUAGE plpgsql
    SET statement_timeout TO '0'
    AS $$
declare yy int;
begin
 select y into yy from ga_q2 where not done order by y limit 1;
 if yy is null then perform cron.unschedule('ga_tick2'); perform ga_finish_s(); return; end if;
 insert into ga_ev(id,tier,symbol_id,d0,gap_atr,atr20)
 select r.id, r.tier, r.symbol_id, r.d0, (x.o0 - x.cprev)/nullif(x.atr,0), x.atr
 from rv_ev r
 cross join lateral (
   select max(o) filter (where rn=1) o0, max(cp) filter (where rn=1) cprev,
          avg(greatest(h,cp)-least(l,cp)) filter (where rn>1 and cp is not null) atr,
          count(*) filter (where rn>1 and cp is not null) nb
   from (select o,h,l, lead(c) over (order by date desc) cp, row_number() over (order by date desc) rn
         from (select date, open*adj_close/close o, high*adj_close/close h, low*adj_close/close l, adj_close c
               from daily_bars where symbol_id=r.symbol_id and date<=r.d0 and close>0 and adj_close>0 order by date desc limit 22) b) b2) x
 where extract(year from r.d0)=yy and r.tier='small' and x.nb>=15
 on conflict do nothing;
 update ga_q2 set done=true where y=yy;
end $$;


--
-- Name: gap_events(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.gap_events() RETURNS jsonb
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
-- Katalog AR_GAP: 2019 gap günleri ve sebepleri (test 101/102). [symbol_id, code, gap günü, gap %, hacim katı, tür, sebep, kaynak, kırılım günü, 1 ay getiri %, 1 ay sektöre göre fark %, 3 ay fark %, haber başlığı]
select coalesce(jsonb_agg(jsonb_build_array(r.symbol_id, r.code, r.ed, r.gap, r.vm, r.tur, r.sebep, r.kaynak, r.bd,
 round(100*m21.ret::numeric,1), round(100*(m21.ret-m21.sret)::numeric,1), round(100*(m63.ret-m63.sret)::numeric,1), r.baslik) order by r.ed, r.code), '[]'::jsonb)
from gap_reason r
left join m101 m21 on m21.symbol_id=r.symbol_id and m21.ed=r.ed and m21.k=21
left join m101 m63 on m63.symbol_id=r.symbol_id and m63.ed=r.ed and m63.k=63
$$;


--
-- Name: gap_news_tick(integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.gap_news_tick(p_n integer DEFAULT 5) RETURNS integer
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare k text; r record; c int:=0;
begin
 update gap_news e set status=h.status_code, items=case when h.status_code=200 then coalesce((h.content::jsonb)->'data','[]'::jsonb) end from net._http_response h where h.id=e.rid and e.status is null;
 update gap_news set rid=null, status=null where status is not null and status<>200;
 select trim(both '"' from value::text) into k from runner_settings where key='stocknews_api_key';
 for r in select id, code, date from gap_news where rid is null order by id limit p_n loop
  update gap_news set rid=net.http_get('https://stocknewsapi.com/api/v1?tickers='||split_part(r.code,'_',1)||'&items=10&date='||to_char(r.date-1,'MMDDYYYY')||'-'||to_char(r.date,'MMDDYYYY')||'&token='||k) where id=r.id;
  c:=c+1;
 end loop; return c;
end $$;


--
-- Name: gz_ebp_collect(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.gz_ebp_collect() RETURNS integer
    LANGUAGE plpgsql
    AS $$
declare r record; v_n int := 0; v_yeni int; v_eski jsonb;
begin
  for r in
    select i.id, h.status_code, h.content, h.error_msg
      from public.abd_faiz_istek i join net._http_response h on h.id = i.req and h.created >= i.at - interval '2 minutes'
     where i.durum = 'gonderildi' and i.kaynak = 'fed_ebp'
  loop
    begin
      if r.status_code <> 200 or r.content !~ '^date,gz_spread,ebp' then raise exception 'HTTP % / beklenmeyen içerik', r.status_code; end if;
      create temp table if not exists gz_ebp_tmp (kod text, tarih date, deger real) on commit drop;
      insert into gz_ebp_tmp
        select k.kod, x[1]::date, (case k.kod when 'GZ_SPREAD' then x[2] else x[3] end)::real
          from (select string_to_array(line, ',') x from regexp_split_to_table(r.content, E'\n') line where line ~ '^\d{4}-\d{2}-\d{2},') l,
               (values ('GZ_SPREAD'), ('EBP')) k(kod)
         where (case k.kod when 'GZ_SPREAD' then x[2] else x[3] end) ~ '^-?[0-9]';
      select jsonb_agg(jsonb_build_array(m.series_code, m.date, m.value, t.deger)) into v_eski
        from gz_ebp_tmp t join public.macro_series m on m.series_code = t.kod and m.date = t.tarih
       where abs(m.value - t.deger) > 1e-6;
      with up as (
        insert into public.macro_series as m (series_code, date, value) select kod, tarih, deger from gz_ebp_tmp
        on conflict (series_code, date) do update set value = excluded.value where abs(m.value - excluded.value) > 1e-6
        returning (xmax = 0) yeni)
      select count(*) filter (where yeni) into v_yeni from up;
      if v_eski is not null or v_yeni > 0 then
        insert into public.veri_log (kapsam, sorun, kanit, islem, gerekce, durum)
        values ('macro_series', 'GZ_SPREAD/EBP aylık güncelleme (Fed ebp_csv.csv)',
                jsonb_build_object('yeni_satir', v_yeni, 'revize_sayisi', coalesce(jsonb_array_length(v_eski), 0), 'eski_degerler [kod,tarih,eski,yeni]', v_eski),
                'Yeni aylar eklendi; revize edilen geçmiş değerlerin üzerine yazıldı (eski değerler kanit''ta)', 'Efe 8 Aralık: GZ/EBP revizyonları üzerine yazılır', 'tamam');
      end if;
      insert into public.runner_settings (key, value, updated_at) values ('gz_ebp_son_ay', to_char(current_date, 'YYYY-MM'), now())
        on conflict (key) do update set value = excluded.value, updated_at = now();
      update public.abd_faiz_istek set durum = 'tamam', satir = v_yeni, fark = coalesce(jsonb_array_length(v_eski), 0) where id = r.id;
    exception when others then
      update public.abd_faiz_istek set durum = 'hata', hata = left(coalesce(r.error_msg, sqlerrm), 300) where id = r.id;
    end;
    v_n := v_n + 1;
  end loop;
  return v_n;
end $$;


--
-- Name: gz_ebp_fire(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.gz_ebp_fire() RETURNS integer
    LANGUAGE plpgsql
    AS $$
declare v_isgunu int; v_ay text := to_char(current_date, 'YYYY-MM');
begin
  select count(*) into v_isgunu from generate_series(date_trunc('month', current_date)::date, current_date, '1 day') d where extract(isodow from d) < 6;
  if v_isgunu < 6 or v_isgunu > 8 then return 0; end if;
  if (select value from public.runner_settings where key = 'gz_ebp_son_ay') = v_ay then return 0; end if;
  insert into public.abd_faiz_istek (kaynak, url, req, at, durum)
  values ('fed_ebp', 'https://www.federalreserve.gov/econres/notes/feds-notes/ebp_csv.csv',
          net.http_get('https://www.federalreserve.gov/econres/notes/feds-notes/ebp_csv.csv', headers := '{"User-Agent":"Mozilla/5.0"}'::jsonb, timeout_milliseconds := 120000),
          now(), 'gonderildi');
  return 1;
end $$;


--
-- Name: haber_er_baslik(jsonb, text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.haber_er_baslik(h jsonb, k text) RETURNS text
    LANGUAGE sql IMMUTABLE
    AS $$ select value from jsonb_each_text(coalesce(h,'{}'::jsonb)) where lower(key)=lower(k) limit 1 $$;


--
-- Name: haber_er_collect(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.haber_er_collect() RETURNS jsonb
    LANGUAGE plpgsql
    AS $$
declare r record; j jsonb; v_n int; v_tok int; v_kalan text; v_ok int:=0; v_tekrar int:=0; v_hata int:=0; v_haber int:=0;
begin
  for r in select s.*, h.status_code st, h.content c, h.headers hd, h.error_msg em from public.haber_er_sorgu s
           join net._http_response h on h.id=s.req and h.created >= s.at - interval '2 minutes' where s.durum='gonderildi' loop
    begin
      v_kalan := public.haber_er_baslik(r.hd,'X-RateLimit-Remaining');
      if v_kalan is not null then
        insert into public.runner_settings(key,value,updated_at) values ('newsapi_kalan', v_kalan, now()) on conflict (key) do update set value=excluded.value, updated_at=now();
      end if;
      if r.st = 429 then
        update public.haber_er_sorgu set durum=case when r.deneme>=4 then 'hata' else 'bekliyor' end, hata='429' where id=r.id; v_tekrar:=v_tekrar+1; continue;
      end if;
      if r.st is distinct from 200 then raise exception 'HTTP % %', r.st, left(coalesce(r.c, r.em),150); end if;
      j := r.c::jsonb;
      if jsonb_typeof(j->'articles'->'results') is distinct from 'array' then raise exception 'yanıt: %', left(r.c,150); end if;
      v_tok := nullif(public.haber_er_baslik(r.hd,'req-tokens'),'')::numeric::int;
      with a as (select e from jsonb_array_elements(j->'articles'->'results') e),
      ins as (insert into public.haber_er (uri, permaticker, code, yayin_utc, kaynak, baslik, url, tur, dil, olay_kimlik, tekrar, alaka, duygu, sorgu_id)
        select e->>'uri', r.permaticker, r.code, (e->>'dateTime')::timestamptz, e->'source'->>'title', e->>'title', e->>'url', e->>'dataType', e->>'lang',
               e->>'eventUri', (e->>'isDuplicate')::boolean, (e->>'relevance')::numeric::int,
               case when jsonb_typeof(e->'sentiment')='number' then (e->>'sentiment')::numeric end, r.id
        from a on conflict (uri, permaticker) do nothing returning 1)
      select count(*) into v_n from ins;
      update public.haber_er_sorgu set durum='tamam', toplam=(j->'articles'->>'totalResults')::int, gelen=jsonb_array_length(j->'articles'->'results'),
             token=v_tok, cekim_zamani=now(), hata=null where id=r.id;
      v_ok := v_ok+1; v_haber := v_haber + v_n;
    exception when others then
      update public.haber_er_sorgu set durum=case when r.deneme>=4 then 'hata' else 'bekliyor' end, hata=left(sqlerrm,200) where id=r.id;
      v_hata := v_hata+1;
    end;
  end loop;
  return jsonb_build_object('tamam',v_ok,'yeni_haber',v_haber,'tekrar',v_tekrar,'hata',v_hata,
    'kalan_token',(select value from public.runner_settings where key='newsapi_kalan'),
    'sirada',(select count(*) from public.haber_er_sorgu where durum in ('bekliyor','gonderildi')));
end $$;


--
-- Name: haber_er_enc(text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.haber_er_enc(t text) RETURNS text
    LANGUAGE sql IMMUTABLE
    AS $$ select replace(replace(replace(replace(replace(t,'%','%25'),'&','%26'),' ','%20'),'''','%27'),',','%2C') $$;


--
-- Name: haber_er_fire(integer, numeric); Type: PROCEDURE; Schema: public; Owner: -
--

CREATE PROCEDURE public.haber_er_fire(IN p_n integer, IN p_bekle numeric DEFAULT 6)
    LANGUAGE plpgsql
    AS $$
declare r record; v_key text; v_i int := 0; v_kalan int;
begin
  select value into v_key from public.runner_settings where key='newsapi_key';
  select nullif(value,'')::int into v_kalan from public.runner_settings where key='newsapi_kalan';
  if v_kalan is not null and v_kalan < 200 then raise notice 'kalan token % < 200, gönderilmedi', v_kalan; return; end if;
  for r in select id, kw, d1, d2 from public.haber_er_sorgu where durum='bekliyor' order by id limit p_n loop
    update public.haber_er_sorgu set req = net.http_get(
      'https://eventregistry.org/api/v1/article/getArticles?apiKey='||v_key||'&resultType=articles&lang=eng&articlesSortBy=date&articlesCount=100&includeArticleBody=false&dataType=news&dataType=pr&'
      ||public.haber_er_kwq(r.kw)||'&dateStart='||r.d1||'&dateEnd='||r.d2, timeout_milliseconds := 60000),
      at=now(), durum='gonderildi', deneme=deneme+1 where id=r.id;
    v_i := v_i + 1;
    if v_i % 3 = 0 then commit; perform pg_sleep(p_bekle); end if;
  end loop;
  commit;
end $$;


--
-- Name: haber_er_kwq(text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.haber_er_kwq(p_kw text) RETURNS text
    LANGUAGE sql IMMUTABLE
    AS $_$ with k as (select regexp_replace(p_kw,'!biz$','') kw, p_kw ~ '!biz$' biz)
 select (select string_agg('keyword='||public.haber_er_enc(x),'&') from unnest(string_to_array(split_part(kw,'#',1),'|')) x)
  || case when position('|' in split_part(kw,'#',1))>0 then '&keywordOper=or' else '' end || '&keywordLoc=title'
  || case when position('#' in kw)>0 then '&conceptUri=http%3A%2F%2Fen.wikipedia.org%2Fwiki%2F'||public.haber_er_enc(split_part(kw,'#',2)) else '' end
  || case when biz then '&categoryUri=news%2FBusiness' else '' end from k $_$;


--
-- Name: ia_fn_m(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.ia_fn_m() RETURNS void
    LANGUAGE plpgsql
    AS $$
begin
create table ia_m as
select e.permaticker, e.ed, e.ny, e.src, e.k0, t0.d d0,
 (select closeadj from sh_sep s where s.permaticker=e.permaticker and s.date=tm2.d) pm2,
 (select closeadj from sh_sep s where s.permaticker=e.permaticker and s.date=tp1.d) pp1,
 (select volume from sh_sep s where s.permaticker=e.permaticker and s.date=t0.d) v0,
 (select avg(volume) from sh_sep s where s.permaticker=e.permaticker and s.date between tm20.d and tm1.d) vavg,
 (select count(*) from sh_sep s where s.permaticker=e.permaticker and s.date between tm20.d and tm1.d) nv,
 (select closeadj from sh_sep s where s.permaticker=e.permaticker and s.date> tp1.d and s.date<=tp61.d order by s.date desc limit 1) p61,
 exp(tp1.lc-tm2.lc)-1 bear, exp(tp61.lc-tp1.lc)-1 b60, tp61.d d61
from ia_ev2 e
join ia_td t0 on t0.k=e.k0
join ia_td tm2 on tm2.k=e.k0-2 join ia_td tm1 on tm1.k=e.k0-1 join ia_td tm20 on tm20.k=e.k0-20
join ia_td tp1 on tp1.k=e.k0+1 left join ia_td tp61 on tp61.k=e.k0+61;
insert into ia_flags(k,v) values ('m','done');
end $$;


--
-- Name: ia_fn_v(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.ia_fn_v() RETURNS void
    LANGUAGE plpgsql
    AS $$
begin
create table ia_v as
select p.permaticker, p.ed, p.g, j k, t.d,
 (select s.closeadj from sh_sep s where s.permaticker=p.permaticker and s.date<=t.d and s.date>=p.d0 order by s.date desc limit 1)/p.pp1 v
from ia_p p cross join generate_series(p.k0+1, p.k0+61) j join ia_td t on t.k=j
where p.g in (1,10);
create index on ia_v(permaticker, ed, k);
insert into ia_flags(k,v) values ('v','done');
end $$;


--
-- Name: ias_fn1(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.ias_fn1() RETURNS void
    LANGUAGE plpgsql
    AS $$
begin
insert into ias_flags(k,v) values('fn1','start') on conflict (k) do update set v='start', t=now();
create table ias_m as
select v.permaticker, v.ticker, v.ed, v.ny, v.i0, c0.d d0,
 (select closeadj from sh_sep s join ias_cal c on c.d=s.date where s.permaticker=v.permaticker and c.i=v.i0-2) p_m2,
 (select closeadj from sh_sep s join ias_cal c on c.d=s.date where s.permaticker=v.permaticker and c.i=v.i0+1) p_p1,
 (select volume from sh_sep s where s.permaticker=v.permaticker and s.date=c0.d) vol0,
 (select avg(s.volume) from sh_sep s join ias_cal c on c.d=s.date where s.permaticker=v.permaticker and c.i between v.i0-20 and v.i0-1) avgv,
 (select count(*) from sh_sep s join ias_cal c on c.d=s.date where s.permaticker=v.permaticker and c.i between v.i0-20 and v.i0-1) navg,
 (select exp(sum(ln(1+c.r))) from ias_cal c where c.i between v.i0-1 and v.i0+1) b_ear,
 (select s.closeadj||'|'||s.date from sh_sep s where s.permaticker=v.permaticker and s.date > c0.d and s.date <= coalesce((select d from ias_cal where i=v.i0+61),'2100-01-01') order by s.date desc limit 1) p61x
from ias_ev3 v join ias_cal c0 on c0.i=v.i0;
insert into ias_flags(k,v) values('fn1','done') on conflict (k) do update set v='done', t=now();
end $$;


--
-- Name: ias_fn2(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.ias_fn2() RETURNS void
    LANGUAGE plpgsql
    AS $$
begin
create table ias_pd as
with base as (
  select e.permaticker, e.i0, e.g, e.p_p1, c.i, c.d, s.closeadj p
  from ias_pos e
  join ias_cal2 c on c.i between e.i0+1 and e.i0+61
  left join sh_sep s on s.permaticker=e.permaticker and s.date=c.d
  where e.g in (1,10)),
b2 as (select *, count(p) over (partition by permaticker,i0 order by i) grp from base),
b3 as (select *, max(p) over (partition by permaticker,i0,grp) pf from b2),
b4 as (select *, lag(pf) over (partition by permaticker,i0 order by i) pprev from b3)
select permaticker,i0,g,i,d, pprev/p_p1 vprev, pf/p_p1 vcur from b4 where i>i0+1;
create index on ias_pd(g,d);
insert into ias_flags(k,v) values('fn2','done') on conflict (k) do update set v='done', t=now();
end $$;


--
-- Name: ias_fn3(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.ias_fn3() RETURNS void
    LANGUAGE plpgsql
    AS $$
begin
create table ias_pd2 as
with base as (
  select e.permaticker, e.ed, e.i0, e.g, e.p_p1, c.i, c.d, s.closeadj p
  from ias_pos e
  join ias_cal2 c on c.i between e.i0+1 and e.i0+61
  left join sh_sep s on s.permaticker=e.permaticker and s.date=c.d
  where e.g in (1,10)),
b2 as (select *, count(p) over (partition by permaticker,ed order by i) grp from base),
b3 as (select *, max(p) over (partition by permaticker,ed,grp) pf from b2),
b4 as (select *, lag(pf) over (partition by permaticker,ed order by i) pprev from b3)
select permaticker,ed,i0,g,i,d, pprev/p_p1 vprev, pf/p_p1 vcur from b4 where i>i0+1;
create index on ias_pd2(g,d);
insert into ias_flags(k,v) values('fn3','done') on conflict (k) do update set v='done', t=now();
end $$;


--
-- Name: ingest_daily_raw(bigint, jsonb); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.ingest_daily_raw(p_symbol_id bigint, p_rows jsonb) RETURNS integer
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare n int; f date; l date;
begin
  insert into daily_bars(symbol_id, date, open, high, low, close, adj_close, volume)
  select p_symbol_id, (r->>'date')::date, (r->>'open')::float8, (r->>'high')::float8, (r->>'low')::float8,
         (r->>'close')::float8, (r->>'adjusted_close')::float8, round((r->>'volume')::numeric)::bigint
  from jsonb_array_elements(p_rows) r
  where jsonb_typeof(r) = 'object' and r->>'date' ~ '^\d{4}-\d{2}-\d{2}' and (r->>'date')::date <= last_closed_day()
  on conflict (symbol_id, date) do update set open=excluded.open, high=excluded.high, low=excluded.low,
    close=excluded.close, adj_close=excluded.adj_close, volume=excluded.volume;
  get diagnostics n = row_count;
  select min(date), max(date) into f, l from daily_bars where symbol_id = p_symbol_id;
  update symbols set first_date = f, last_date = l where id = p_symbol_id;
  insert into data_loads(table_name, source, symbol_id, row_count, date_from, date_to) values ('daily_bars', 'eodhd', p_symbol_id, n, f, l);
  return n;
end $$;


--
-- Name: ingest_divs_raw(bigint, jsonb); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.ingest_divs_raw(p_symbol_id bigint, p_rows jsonb) RETURNS integer
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare n int;
begin
  delete from corp_divs where symbol_id=p_symbol_id;
  insert into corp_divs(symbol_id, date, value, adj_value, currency, pay_date)
  select p_symbol_id, (r->>'date')::date, coalesce((r->>'unadjustedValue')::float8, (r->>'value')::float8), (r->>'value')::float8, r->>'currency',
    case when r->>'paymentDate' ~ '^\d{4}-\d{2}-\d{2}' then (r->>'paymentDate')::date end
  from jsonb_array_elements(p_rows) r where r->>'date' ~ '^\d{4}-\d{2}-\d{2}'
  on conflict (symbol_id, date) do update set value = corp_divs.value + excluded.value, adj_value = corp_divs.adj_value + excluded.adj_value;
  get diagnostics n = row_count;
  insert into data_loads(table_name, source, symbol_id, row_count) values ('corp_divs', 'eodhd', p_symbol_id, n);
  return n;
end $$;


--
-- Name: ingest_fin_core(bigint, jsonb); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.ingest_fin_core(p_symbol_id bigint, p_data jsonb) RETURNS integer
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $_$
declare g jsonb := coalesce(p_data->'General','{}'); fin jsonb := coalesce(p_data->'Financials','{}'); n int := 0; fr text; fk text;
begin
  perform ingest_fund_raw(p_symbol_id, p_data);
  update fund_snapshot set cik=nullif(g->>'CIK',''), isin=nullif(g->>'ISIN',''), cusip=nullif(g->>'CUSIP',''),
    fiscal_year_end=nullif(g->>'FiscalYearEnd',''), name=g->>'Name' where symbol_id=p_symbol_id;
  delete from fin_q where symbol_id=p_symbol_id;
  foreach fr in array array['q','y'] loop
    fk := case fr when 'q' then 'quarterly' else 'yearly' end;
    insert into fin_q(symbol_id,freq,period,filing_date,filing_src,currency,revenue,gross_profit,op_income,ebitda,net_income,
      total_assets,total_liab,equity,cash,total_debt,shares_bs,cfo,capex,fcf)
    select p_symbol_id, fr, k::date,
      coalesce(nullif(i->>'filing_date',''), nullif(b->>'filing_date',''), nullif(c->>'filing_date',''))::date,
      case when coalesce(i->>'filing_date',b->>'filing_date',c->>'filing_date','') <> '' then 'eodhd' end,
      coalesce(i->>'currency_symbol', b->>'currency_symbol'),
      f8(i->>'totalRevenue'), f8(i->>'grossProfit'), f8(i->>'operatingIncome'), f8(i->>'ebitda'), f8(i->>'netIncome'),
      f8(b->>'totalAssets'), f8(b->>'totalLiab'), f8(b->>'totalStockholderEquity'), coalesce(f8(b->>'cashAndShortTermInvestments'), f8(b->>'cash')),
      f8(b->>'shortLongTermDebtTotal'), f8(b->>'commonStockSharesOutstanding'),
      f8(c->>'totalCashFromOperatingActivities'), f8(c->>'capitalExpenditures'), f8(c->>'freeCashFlow')
    from (select k from jsonb_object_keys(coalesce(fin->'Income_Statement'->fk,'{}')) k
          union select k from jsonb_object_keys(coalesce(fin->'Balance_Sheet'->fk,'{}')) k
          union select k from jsonb_object_keys(coalesce(fin->'Cash_Flow'->fk,'{}')) k) ks,
      lateral (select fin->'Income_Statement'->fk->ks.k i, fin->'Balance_Sheet'->fk->ks.k b, fin->'Cash_Flow'->fk->ks.k c) x
    where k ~ '^\d{4}-\d{2}-\d{2}$' and k >= '1999-01-01';
  end loop;
  get diagnostics n = row_count;
  delete from eps_hist where symbol_id=p_symbol_id;
  insert into eps_hist(symbol_id,period,report_date,timing,eps_actual,eps_estimate,surprise_pct)
  select p_symbol_id, k::date, nullif(v->>'reportDate','')::date, v->>'beforeAfterMarket', f8(v->>'epsActual'), f8(v->>'epsEstimate'), f8(v->>'surprisePercent')
  from jsonb_each(coalesce(p_data->'Earnings'->'History','{}')) e(k,v) where k ~ '^\d{4}-\d{2}-\d{2}$' and k >= '1999-01-01';
  return n;
end $_$;


--
-- Name: ingest_fin_raw(bigint, jsonb); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.ingest_fin_raw(p_symbol_id bigint, p_data jsonb) RETURNS integer
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
-- Tam temel veri: bilanço/EPS (ingest_fin_core) + hisse adedi geçmişi ve sektör (ingest_fund_raw) + tür/ülke (mid/small seçimi için). Tek EODHD çağrısı (10 kredi).
declare n int; g jsonb := coalesce(p_data->'General','{}'::jsonb);
begin
  n := ingest_fin_core(p_symbol_id, p_data);
  perform ingest_fund_raw(p_symbol_id, p_data);
  update fund_snapshot set sec_type = g->>'Type', country_iso = g->>'CountryISO', home_category = g->>'HomeCategory', ipo_date = nullif(g->>'IPODate','')::date where symbol_id = p_symbol_id;
  return n;
end $$;


--
-- Name: ingest_fund_raw(bigint, jsonb); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.ingest_fund_raw(p_symbol_id bigint, p_data jsonb) RETURNS integer
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare g jsonb; h jsonb; os jsonb; n int := 0; v_upd date;
begin
  g := coalesce(p_data->'General', '{}'::jsonb);
  h := coalesce(p_data->'Highlights', '{}'::jsonb);
  os := coalesce(p_data->'outstandingShares'->'quarterly', '{}'::jsonb);
  v_upd := nullif(g->>'UpdatedAt','')::date;
  insert into fund_snapshot(symbol_id, mcap_base, mcap_base_date, shares_now, sector, industry, gic_sector, gic_industry, is_delisted, delisted_date, updated_at, loaded_at)
  values (p_symbol_id, nullif(h->>'MarketCapitalization','')::numeric,
    (select max(date) from daily_bars where symbol_id = p_symbol_id and date <= coalesce(v_upd, current_date)),
    nullif(p_data->'SharesStats'->>'SharesOutstanding','')::numeric,
    g->>'Sector', g->>'Industry', g->>'GicSector', g->>'GicIndustry',
    (g->>'IsDelisted')::boolean, nullif(g->>'DelistedDate','')::date, v_upd, now())
  on conflict (symbol_id) do update set mcap_base=excluded.mcap_base, mcap_base_date=excluded.mcap_base_date,
    shares_now=excluded.shares_now, sector=excluded.sector, industry=excluded.industry, gic_sector=excluded.gic_sector,
    gic_industry=excluded.gic_industry, is_delisted=excluded.is_delisted, delisted_date=excluded.delisted_date,
    updated_at=excluded.updated_at, loaded_at=now();
  if jsonb_typeof(os) = 'object' then
    insert into shares_history(symbol_id, date, shares)
    select p_symbol_id, (v->>'dateFormatted')::date, (v->>'shares')::numeric
    from jsonb_each(os) e(k, v)
    where v->>'dateFormatted' ~ '^\d{4}-\d{2}-\d{2}' and (v->>'shares')::numeric > 0
    on conflict (symbol_id, date) do update set shares = excluded.shares;
    get diagnostics n = row_count;
  end if;
  insert into data_loads(table_name, source, symbol_id, row_count) values ('fund_snapshot', 'eodhd:fundamentals', p_symbol_id, n);
  return n;
end $$;


--
-- Name: ingest_income_raw(bigint, jsonb); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.ingest_income_raw(p_symbol_id bigint, p_data jsonb) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $_$
begin
  insert into income_q(symbol_id, date, filing_date, revenue, net_income, op_income, currency)
  select p_symbol_id, (v->>'date')::date,
    case when v->>'filing_date' ~ '^\d{4}-\d{2}-\d{2}' then (v->>'filing_date')::date end,
    case when v->>'totalRevenue' ~ '^-?[0-9.]+([eE][-+]?[0-9]+)?$' then (v->>'totalRevenue')::numeric end,
    case when v->>'netIncome' ~ '^-?[0-9.]+([eE][-+]?[0-9]+)?$' then (v->>'netIncome')::numeric end,
    case when v->>'operatingIncome' ~ '^-?[0-9.]+([eE][-+]?[0-9]+)?$' then (v->>'operatingIncome')::numeric end,
    v->>'currency_symbol'
  from jsonb_each(case when jsonb_typeof(p_data)='object' then p_data else '{}'::jsonb end) e(k, v)
  where jsonb_typeof(v)='object' and v->>'date' ~ '^\d{4}-\d{2}-\d{2}'
  on conflict (symbol_id, date) do update set filing_date=excluded.filing_date, revenue=excluded.revenue,
    net_income=excluded.net_income, op_income=excluded.op_income, currency=excluded.currency;
end $_$;


--
-- Name: ingest_minute_raw(bigint, jsonb); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.ingest_minute_raw(p_symbol_id bigint, p_rows jsonb) RETURNS integer
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $_$
declare n int; f timestamptz; l timestamptz;
begin
  insert into minute_bars(symbol_id, ts, open, high, low, close, volume)
  select p_symbol_id, to_timestamp((r->>'timestamp')::bigint), (r->>'open')::real, (r->>'high')::real,
         (r->>'low')::real, (r->>'close')::real, round(coalesce((r->>'volume')::numeric,0))::bigint
  from jsonb_array_elements(p_rows) r
  where jsonb_typeof(r) = 'object' and r->>'timestamp' ~ '^\d+$'
  on conflict (symbol_id, ts) do update set open=excluded.open, high=excluded.high, low=excluded.low,
    close=excluded.close, volume=excluded.volume;
  get diagnostics n = row_count;
  select min(to_timestamp((r->>'timestamp')::bigint)), max(to_timestamp((r->>'timestamp')::bigint)) into f, l
  from jsonb_array_elements(p_rows) r where jsonb_typeof(r) = 'object' and r->>'timestamp' ~ '^\d+$';
  insert into data_loads(table_name, source, symbol_id, row_count, date_from, date_to)
  values ('minute_bars', 'eodhd', p_symbol_id, n, f::date, l::date);
  return n;
end $_$;


--
-- Name: ingest_range_raw(integer, jsonb); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.ingest_range_raw(p_symbol_id integer, p_rows jsonb) RETURNS integer
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
begin
  insert into symbol_range(symbol_id, first_date, last_date, n_bars)
  select p_symbol_id, min((r->>'date')::date), max((r->>'date')::date), count(*) from jsonb_array_elements(p_rows) r
  on conflict (symbol_id) do update set first_date=excluded.first_date, last_date=excluded.last_date, n_bars=excluded.n_bars, checked_at=now();
  -- Aylık kapanış ve hacim (2003 sonrası): nominal hacim = düzeltilmiş kapanış × (split düzeltilmiş) hacim
  insert into monthly_nv(symbol_id, m, close, adj_close, volume, nv)
  select p_symbol_id, date_trunc('month',(r->>'date')::date)::date, f8(r->>'close'), f8(r->>'adjusted_close'), f8(r->>'volume'),
         f8(r->>'adjusted_close') * f8(r->>'volume')
  from jsonb_array_elements(p_rows) r where (r->>'date') >= '2003-01-01'
  on conflict (symbol_id, m) do update set close=excluded.close, adj_close=excluded.adj_close, volume=excluded.volume, nv=excluded.nv;
  return 1;
end $$;


--
-- Name: ingest_splits_raw(bigint, jsonb); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.ingest_splits_raw(p_symbol_id bigint, p_rows jsonb) RETURNS integer
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare n int;
begin
  delete from corp_splits where symbol_id=p_symbol_id;
  insert into corp_splits(symbol_id, date, ratio, factor, kind)
  select p_symbol_id, (r->>'date')::date, r->>'split',
    split_part(r->>'split','/',1)::float8 / nullif(split_part(r->>'split','/',2)::float8,0), split_kind(r->>'split')
  from jsonb_array_elements(p_rows) r where r->>'date' ~ '^\d{4}-\d{2}-\d{2}' and r->>'split' like '%/%'
  on conflict do nothing;
  get diagnostics n = row_count;
  perform corp_split_fix_apply(p_symbol_id); -- elle düzeltmeler (corp_split_fix) EODHD verisinin üstüne
  insert into data_loads(table_name, source, symbol_id, row_count) values ('corp_splits', 'eodhd', p_symbol_id, n);
  return n;
end $$;


--
-- Name: ingest_symbols_raw(text, jsonb, jsonb); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.ingest_symbols_raw(p_exchange text, p_active jsonb, p_delisted jsonb) RETURNS integer
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
begin
  insert into eodhd_list_blob(exchange, active, delisted) values (p_exchange, p_active, p_delisted);
  return 1;
end $$;


--
-- Name: ins_collect(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.ins_collect() RETURNS jsonb
    LANGUAGE plpgsql
    AS $$
-- Yalnız Form 4 linkindeki şirket CIK'i = sh_tickers2.cik olan işlemler alınır (ticker başka şirkete geçmişse yanlış şirket gelmesin)
declare r record; j jsonb; v_n int; v_len int; v_cik bigint; v_yab int; n_ok int := 0; n_err int := 0;
begin
  for r in select q.*, h.status_code, h.content, h.error_msg from insider_istek q
           join net._http_response h on h.id = q.req and h.created >= q.at - interval '2 minutes'
           where q.durum = 'gonderildi' loop
    begin
      if r.status_code = 200 and left(ltrim(r.content),1) = '[' then
        j := r.content::jsonb;
        select max(t.cik) into v_cik from sh_tickers2 t where t.permaticker = r.permaticker;
        with e as (select x, nullif(substring(x->>'link' from 'edgar/data/([0-9]+)/'),'')::bigint lcik from jsonb_array_elements(j) x)
        select count(*) filter (where v_cik is null or lcik = v_cik), count(*) filter (where v_cik is not null and lcik is distinct from v_cik)
          into v_len, v_yab from e;
        insert into insider_islem(eid, permaticker, sorgu_ticker, islem_tarihi, rapor_tarihi, sahip_adi, sahip_cik, iliski, unvan, kod,
                                  adet, fiyat, alis_satis, islem_sonrasi_adet, link, cekildi)
        select r.eid, r.permaticker, r.adaylar[r.aday_i], (x->>'transactionDate')::date, (x->>'reportDate')::date, x->>'ownerName', x->>'ownerCik',
               x->>'ownerRelationship', x->>'ownerTitle', x->>'transactionCode', (x->>'transactionAmount')::numeric, (x->>'transactionPrice')::numeric,
               x->>'transactionAcquiredDisposed', (x->>'postTransactionAmount')::numeric, x->>'link', now()
        from jsonb_array_elements(j) x
        where v_cik is null or nullif(substring(x->>'link' from 'edgar/data/([0-9]+)/'),'')::bigint = v_cik
        on conflict do nothing;
        get diagnostics v_n = row_count;
        update insider_istek set yabanci = yabanci + v_yab where eid = r.eid;
        if v_len > 0 then
          update insider_istek set durum = 'bitti', bulunan_ticker = adaylar[aday_i], islem = v_n, sinir_dolu = (jsonb_array_length(j) >= 1000) where eid = r.eid;
        elsif r.aday_i < coalesce(array_length(r.adaylar,1),1) then
          update insider_istek set aday_i = aday_i + 1, durum = 'bekliyor' where eid = r.eid;
        else
          insert into insider_bos values (r.eid, to_jsonb(r.adaylar), left(r.content, 500))
            on conflict (eid) do update set denenen_tickerlar = excluded.denenen_tickerlar, cevap = excluded.cevap;
          update insider_istek set durum = 'bos' where eid = r.eid;
        end if;
        n_ok := n_ok + 1;
      else
        update insider_istek set durum = case when deneme >= 6 then 'hata' else 'bekliyor' end,
          hata = coalesce(r.status_code::text,'')||' '||coalesce(left(r.error_msg,80),'')||' '||coalesce(left(r.content,120),'') where eid = r.eid;
        n_err := n_err + 1;
      end if;
    exception when others then
      update insider_istek set durum = 'hata', hata = left(sqlerrm,200) where eid = r.eid;
      n_err := n_err + 1;
    end;
  end loop;
  return jsonb_build_object('islenen', n_ok, 'hata', n_err,
    'kalan', (select count(*) from insider_istek where durum in ('bekliyor','gonderildi')));
end $$;


--
-- Name: ins_fire(integer); Type: PROCEDURE; Schema: public; Owner: -
--

CREATE PROCEDURE public.ins_fire(IN p_max integer DEFAULT 300)
    LANGUAGE plpgsql
    AS $$
-- EODHD insider-transactions (10 API çağrısı/istek); saniyede ~5 istek
declare v_key text; r record; i int := 0;
begin
  select value into v_key from runner_settings where key = 'eodhd_api_key';
  for r in select eid, adaylar[aday_i] t, d0d from insider_istek where durum = 'bekliyor' order by d0d desc, eid limit p_max loop
    update insider_istek set
      req = net.http_get('https://eodhd.com/api/insider-transactions?code='||r.t||'.US&from='||to_char(r.d0d-90,'YYYY-MM-DD')
                         ||'&to='||to_char(r.d0d+60,'YYYY-MM-DD')||'&limit=1000&fmt=json&api_token='||v_key, timeout_milliseconds := 60000),
      at = now(), durum = 'gonderildi', hata = null, deneme = deneme + 1
    where eid = r.eid;
    i := i + 1;
    if i % 5 = 0 then commit; perform pg_sleep(1.05); end if;
  end loop;
  commit;
end $$;


--
-- Name: intraday_build_bars(timestamp with time zone, timestamp with time zone); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.intraday_build_bars(_from timestamp with time zone, _to timestamp with time zone) RETURNS integer
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare lim timestamptz; n1 int; n2 int;
begin
  select max(ts) + interval '1 minute' into lim from minute_bars where symbol_id = 1335;
  if lim is null then return 0; end if;
  insert into intraday_bars_15m (ts, open, high, low, close, volume)
  select b, (array_agg(open order by ts))[1], max(high), min(low), (array_agg(close order by ts desc))[1], sum(volume)
  from (select date_bin('15 minutes', ts, '2000-01-01 00:00+00') b, ts, intraday_px(open) open, intraday_px(high) high, intraday_px(low) low, intraday_px(close) close, volume
        from minute_bars where symbol_id = 1335 and ts >= _from and ts < _to and intraday_fx_open(ts)) x
  group by b having b + interval '15 minutes' <= lim
  on conflict (ts) do update set open=excluded.open, high=excluded.high, low=excluded.low, close=excluded.close, volume=excluded.volume;
  get diagnostics n1 = row_count;
  insert into intraday_bars_4h (ts, open, high, low, close, volume)
  select b, (array_agg(open order by ts))[1], max(high), min(low), (array_agg(close order by ts desc))[1], sum(volume)
  from (select date_bin('4 hours', ts, '2000-01-01 00:00+00') b, ts, intraday_px(open) open, intraday_px(high) high, intraday_px(low) low, intraday_px(close) close, volume
        from minute_bars where symbol_id = 1335 and ts >= _from and ts < _to and intraday_fx_open(ts)) x
  group by b having b + interval '4 hours' <= lim
  on conflict (ts) do update set open=excluded.open, high=excluded.high, low=excluded.low, close=excluded.close, volume=excluded.volume;
  get diagnostics n2 = row_count;
  return n1 + n2;
end $$;


--
-- Name: intraday_build_session_days(date, date); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.intraday_build_session_days(_from date, _to date) RETURNS integer
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare lim timestamptz; n int;
begin
  select max(ts) + interval '1 minute' into lim from minute_bars where symbol_id = 1335;
  if lim is null then return 0; end if;
  insert into intraday_session_days (session_date, session_code, start_utc, end_utc, open, high, low, close, volume, bar_count, expected_bars)
  select w.d, w.code, w.s, w.e, x.o, x.h, x.l, x.c, x.v, x.n, (extract(epoch from w.e - w.s) / 60)::int
  from (select d::date d, s.code,
          ((d::date + s.start_local)::timestamp at time zone s.start_tz) s,
          ((d::date + s.end_local)::timestamp at time zone s.end_tz) e
        from generate_series(_from, _to, interval '1 day') d cross join intraday_sessions s
        where extract(isodow from d) between 1 and 5) w
  cross join lateral (
    select intraday_px((array_agg(b.open order by b.ts))[1]) o, intraday_px(max(b.high)) h, intraday_px(min(b.low)) l,
      intraday_px((array_agg(b.close order by b.ts desc))[1]) c, sum(b.volume) v, count(*)::int n
    from minute_bars b where b.symbol_id = 1335 and b.ts >= w.s and b.ts < w.e and intraday_fx_open(b.ts)) x
  where w.e <= lim and x.n > 0
  on conflict (session_date, session_code) do update set start_utc=excluded.start_utc, end_utc=excluded.end_utc,
    open=excluded.open, high=excluded.high, low=excluded.low, close=excluded.close, volume=excluded.volume,
    bar_count=excluded.bar_count, expected_bars=excluded.expected_bars;
  get diagnostics n = row_count;
  return n;
end $$;


--
-- Name: intraday_compute_regime(text, integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.intraday_compute_regime(p_symbol text DEFAULT 'EURUSD'::text, p_confirm integer DEFAULT 5) RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare
  r record; v_dir text; v_heat text; v_cand text; v_run int := 0; v_n int := 0;
begin
  if p_symbol <> 'EURUSD' then return jsonb_build_object('status','unsupported_symbol'); end if;
  delete from intraday_regime_daily where symbol = p_symbol;
  insert into intraday_regime_daily(symbol, date, close, dist_ma50, atr14_pct, vol20, dir_pct, atr_pct_rank, vol_pct_rank, heat_pct, day_dir, day_heat, day_label)
  with d as (
    select (ts at time zone 'UTC')::date dt, max(high) h, min(low) l,
           (array_agg(close order by ts desc))[1] c, sum(volume) v
    from intraday_bars_4h group by 1
    having extract(isodow from (ts at time zone 'UTC')::date) < 6),
  d2 as (select *, lag(c) over (order by dt) pc from d),
  d3 as (select dt, c,
      (c - avg(c) over w50) / avg(c) over w50 dir,
      avg(greatest(h-l, abs(h-coalesce(pc,c)), abs(l-coalesce(pc,c))) / c) over w14 atr,
      avg(v) over w20 vol,
      row_number() over (order by dt) rn
    from d2 window w50 as (order by dt rows 49 preceding), w14 as (order by dt rows 13 preceding), w20 as (order by dt rows 19 preceding)),
  p as (select a.dt, a.c, a.dir, a.atr, a.vol,
      100.0 * count(*) filter (where b.dir < a.dir) / count(*) dp,
      100.0 * count(*) filter (where b.atr < a.atr) / count(*) ap,
      100.0 * count(*) filter (where b.vol < a.vol) / count(*) vp
    from d3 a join d3 b on b.rn between a.rn - 249 and a.rn
    where a.rn >= 300 group by a.dt, a.c, a.dir, a.atr, a.vol)
  select p_symbol, dt, c, dir, atr, vol, round(dp,2), round(ap,2), round(vp,2), round((ap+vp)/2,2),
    case when dp >= 66.67 then 'Boğa' when dp <= 33.33 then 'Ayı' else 'Yatay' end,
    case when (ap+vp)/2 >= 66.67 then 'hareketli' when (ap+vp)/2 <= 33.33 then 'durgun' else 'normal' end, null
  from p;
  update intraday_regime_daily set day_label = day_dir || ' ' || day_heat where symbol = p_symbol;
  for r in select date, day_dir, day_heat, day_label from intraday_regime_daily where symbol = p_symbol order by date loop
    v_n := v_n + 1;
    if v_dir is null then v_dir := r.day_dir; v_heat := r.day_heat; v_cand := null; v_run := 0;
    elsif r.day_label = v_dir || ' ' || v_heat then v_cand := null; v_run := 0;
    else
      if r.day_label = v_cand then v_run := v_run + 1; else v_cand := r.day_label; v_run := 1; end if;
      if v_run >= p_confirm then v_dir := r.day_dir; v_heat := r.day_heat; v_cand := null; v_run := 0; end if;
    end if;
    update intraday_regime_daily set regime_dir = v_dir, regime_heat = v_heat, regime = v_dir || ' ' || v_heat,
      pending_label = v_cand, pending_days = v_run, updated_at = now()
    where symbol = p_symbol and date = r.date;
  end loop;
  return jsonb_build_object('status','ok','days',v_n,'last',(select max(date) from intraday_regime_daily where symbol=p_symbol));
end $$;


--
-- Name: intraday_fx_open(timestamp with time zone); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.intraday_fx_open(_ts timestamp with time zone) RETURNS boolean
    LANGUAGE sql IMMUTABLE
    SET search_path TO 'public'
    AS $$
  select case extract(isodow from l) when 6 then false when 7 then l::time >= '17:00' when 5 then l::time < '17:00' else true end
  from (select _ts at time zone 'America/New_York' l) x $$;


--
-- Name: intraday_px(real); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.intraday_px(x real) RETURNS numeric
    LANGUAGE sql IMMUTABLE
    AS $$ select trim_scale(round(x::float8::numeric, 6)) $$;


--
-- Name: intraday_session_bars1(date, date); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.intraday_session_bars1(_from date, _to date) RETURNS TABLE(session_date date, session_code text, bars jsonb)
    LANGUAGE sql STABLE
    SET search_path TO 'public'
    AS $$
  select sd.session_date, sd.session_code, x.bars from intraday_session_days sd
  cross join lateral (select coalesce(jsonb_agg(jsonb_build_array(extract(epoch from b.ts)::bigint, intraday_px(b.high), intraday_px(b.low), intraday_px(b.close)) order by b.ts), '[]'::jsonb) bars
    from minute_bars b where b.symbol_id = 1335 and b.ts >= sd.start_utc and b.ts < sd.end_utc and intraday_fx_open(b.ts)) x
  where sd.session_date between _from and _to order by sd.session_date, sd.session_code $$;


--
-- Name: intraday_session_bars15(date, date); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.intraday_session_bars15(_from date, _to date) RETURNS TABLE(session_date date, session_code text, bars jsonb)
    LANGUAGE sql STABLE
    SET search_path TO 'public'
    AS $$
  select sd.session_date, sd.session_code, x.bars from intraday_session_days sd
  cross join lateral (select coalesce(jsonb_agg(jsonb_build_array(extract(epoch from b.ts)::bigint, b.open, b.high, b.low, b.close, b.volume) order by b.ts), '[]'::jsonb) bars
    from intraday_bars_15m b where b.ts >= sd.start_utc and b.ts + interval '15 minutes' <= sd.end_utc) x
  where sd.session_date between _from and _to order by sd.session_date, sd.session_code $$;


--
-- Name: intraday_session_slices(date, date, integer, integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.intraday_session_slices(_from date, _to date, _period integer, _ib integer) RETURNS TABLE(session_date date, session_code text, slices jsonb, ib_high numeric, ib_low numeric)
    LANGUAGE sql STABLE
    SET search_path TO 'public'
    AS $$
  select sd.session_date, sd.session_code,
    (select jsonb_agg(jsonb_build_array(h, l) order by k) from (
       select floor(extract(epoch from b.ts - sd.start_utc) / (60 * _period))::int k, intraday_px(max(b.high)) h, intraday_px(min(b.low)) l
       from minute_bars b where b.symbol_id = 1335 and b.ts >= sd.start_utc and b.ts < sd.end_utc and intraday_fx_open(b.ts) group by 1) s),
    (select intraday_px(max(b.high)) from minute_bars b where b.symbol_id = 1335 and b.ts >= sd.start_utc and b.ts < least(sd.end_utc, sd.start_utc + make_interval(mins => _ib)) and intraday_fx_open(b.ts)),
    (select intraday_px(min(b.low)) from minute_bars b where b.symbol_id = 1335 and b.ts >= sd.start_utc and b.ts < least(sd.end_utc, sd.start_utc + make_interval(mins => _ib)) and intraday_fx_open(b.ts))
  from intraday_session_days sd where sd.session_date between _from and _to order by sd.session_date, sd.session_code $$;


--
-- Name: ipo_ad_duzelt(text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.ipo_ad_duzelt(t text) RETURNS text
    LANGUAGE plpgsql IMMUTABLE
    AS $$ begin
  if t ~ 'Ã|Ä|Å' then return convert_from(convert_to(t, 'LATIN1'), 'UTF8'); end if;
  return t;
exception when others then return t;
end $$;


--
-- Name: ipo_getiri_yenile(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.ipo_getiri_yenile() RETURNS integer
    LANGUAGE plpgsql
    AS $$
declare v_n int;
begin
  with p as (select i.pazar, i.anahtar, i.ilk_kapanis, i.arz_fiyati, s.rn, s.v
             from public.ipo i
             cross join lateral (select row_number() over (order by d) rn, v from (
                select date d, closeadj::numeric v from public.sh_sep where i.pazar='US' and permaticker=i.anahtar and date >= i.ilk_islem
                union all select date, (close*adj_factor)::numeric from public.daily_bars where i.pazar='TR' and symbol_id=i.anahtar and date >= i.ilk_islem) z order by d limit 253) s
             where (i.getiri_1a is null or i.getiri_3a is null or i.getiri_1y is null) and i.ilk_islem is not null and i.arz_fiyati > 0),
  g as (select pazar, anahtar,
          round(max(ilk_kapanis/arz_fiyati*v) filter (where rn=22) / nullif(max(v) filter (where rn=1),0) - 1, 4) g1,
          round(max(ilk_kapanis/arz_fiyati*v) filter (where rn=64) / nullif(max(v) filter (where rn=1),0) - 1, 4) g3,
          round(max(ilk_kapanis/arz_fiyati*v) filter (where rn=253) / nullif(max(v) filter (where rn=1),0) - 1, 4) g12
        from p group by 1,2),
  u as (update public.ipo i set getiri_1a=coalesce(i.getiri_1a,g.g1), getiri_3a=coalesce(i.getiri_3a,g.g3), getiri_1y=coalesce(i.getiri_1y,g.g12), guncelleme=now()
        from g where i.pazar=g.pazar and i.anahtar=g.anahtar
          and (i.getiri_1a is distinct from coalesce(i.getiri_1a,g.g1) or i.getiri_3a is distinct from coalesce(i.getiri_3a,g.g3) or i.getiri_1y is distinct from coalesce(i.getiri_1y,g.g12)) returning 1)
  select count(*) into v_n from u;
  return v_n;
end $$;


--
-- Name: ipo_hafta_baslat(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.ipo_hafta_baslat() RETURNS integer
    LANGUAGE plpgsql
    AS $$
declare v_n int;
begin
  insert into public.ipo_istek (ay, kaynak, durum)
  select 'nq_'||to_char(d,'YYYY-MM'), 'nasdaq', 'bekliyor' from unnest(array[date_trunc('month', current_date), date_trunc('month', current_date) - interval '1 month']) d
  union all select 'hz_'||y, 'halkarz_yil', 'bekliyor' from unnest(array[extract(year from current_date)::int, extract(year from current_date - 31)::int]) y group by y
  on conflict (ay) do update set durum='bekliyor', req=null;
  update public.ipo_istek set durum='bekliyor', req=null where kaynak='halkarz_detay' and durum='liste_bekliyor';
  select count(*) into v_n from public.ipo_istek where durum='bekliyor';
  return v_n;
end $$;


--
-- Name: ipo_hafta_collect(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.ipo_hafta_collect() RETURNS jsonb
    LANGUAGE plpgsql
    AS $_$
-- 16 Aralık 2026 düzeltme: TR ilk gün = halkarz "Bist İlk İşlem Tarihi" ve sonrası ilk bar (öncesindeki listeleme öncesi barlar yok sayılır);
-- ilk_kapanis = İş Yatırım ham kapanışı (tr_isy), yoksa daily_bars close; ilk_acilis = daily_bars open × (ilk_kapanis / daily_bars close);
-- ad UTF-8 çift çözümü düzeltilir; "Kısmi Bölünme" (arz değil) alınmaz; fiyat aralıklı arzda arz_fiyati boş kalır (halkarz kesin fiyat vermiyor).
declare r record; v jsonb; v_nq int:=0; v_tr int:=0; v_bek int:=0; v_hata int:=0; v_onar int:=0; v_id bigint; v_ilk date;
begin
  for r in select i.*, h.status_code st, h.content c from public.ipo_istek i join net._http_response h on h.id=i.req and h.created >= i.at - interval '2 minutes' where i.durum='gonderildi' loop
    begin
      if r.st is distinct from 200 then raise exception 'HTTP %', r.st; end if;
      if r.kaynak='nasdaq' then
        with x as (select e from jsonb_array_elements(case when jsonb_typeof(r.c::jsonb->'data'->'priced'->'rows')='array' then r.c::jsonb->'data'->'priced'->'rows' else '[]' end) e),
        u as (insert into public.ipo_nasdaq (deal_id, ticker, company, exchange, price, shares, amount, priced_date, status, ay, alindi)
              select e->>'dealID', e->>'proposedTickerSymbol', e->>'companyName', e->>'proposedExchange', nullif(replace(e->>'proposedSharePrice',',',''),'')::numeric,
                     nullif(replace(e->>'sharesOffered',',',''),'')::numeric, nullif(regexp_replace(e->>'dollarValueOfSharesOffered','[$,]','','g'),'')::numeric,
                     to_date(e->>'pricedDate','MM/DD/YYYY'), e->>'dealStatus', substr(r.ay,4), now() from x
              on conflict (deal_id) do update set price=excluded.price, shares=excluded.shares, amount=excluded.amount, priced_date=excluded.priced_date, status=excluded.status, alindi=now() returning 1)
        select count(*) into v_nq from u;
        update public.ipo_istek set durum='bitti' where ay=r.ay;
      elsif r.kaynak='halkarz_yil' then
        insert into public.ipo_istek (ay, kaynak, durum)
        select distinct 'hzd_'||s, 'halkarz_detay', 'bekliyor' from (select (regexp_matches(r.c, '<a href="https://halkarz.com/([a-z0-9-]+)/"', 'g'))[1] s) z
        where s ~ '-a-s(-[0-9]+)?$' and not exists (select 1 from public.ipo i where i.pazar='TR' and i.kaynak_id=z.s)
        on conflict (ay) do update set durum='bekliyor', req=null where public.ipo_istek.durum not in ('bitti','bolunme');
        update public.ipo_istek set durum='bitti' where ay=r.ay;
      elsif r.kaynak='halkarz_onar' then
        update public.ipo_istek set veri=public.ipo_hz_ayikla(r.c), durum='bitti' where ay=r.ay; v_onar := v_onar+1;
      else
        v := public.ipo_hz_ayikla(r.c);
        update public.ipo_istek set veri=v where ay=r.ay;
        if (v->>'bolunme')::boolean is true then update public.ipo_istek set durum='bolunme' where ay=r.ay; continue; end if;
        select id into v_id from public.symbols where exchange='IS' and code = coalesce((select new from public.tr_code_map where old=v->>'kod'), v->>'kod') limit 1;
        v_ilk := (v->>'ilk_islem')::date;
        if v_ilk is null or v_id is null or not exists (select 1 from public.daily_bars where symbol_id=v_id and date >= v_ilk) then
          update public.ipo_istek set durum='liste_bekliyor' where ay=r.ay; v_bek := v_bek+1; continue;
        end if;
        insert into public.ipo (pazar, anahtar, kod, arz_kodu, ad, borsa, sektor, endustri, arz_tarihi, ilk_islem, arz_fiyati, arz_adet, arz_tutari, para, arz_tutari_usd,
                                toplam_pay, halka_aciklik, ilk_acilis, ilk_kapanis, ilk_gun_getiri, kaynak, kaynak_id, guncelleme)
        select 'TR', v_id, s.code, v->>'kod', public.ipo_ad_duzelt(coalesce(sb.ad, s.name, s.code)), v->>'pazar', sb.sektor, sb.endustri, v_ilk, b.date,
               (v->>'fiyat')::numeric, (v->>'pay')::numeric, round((v->>'fiyat')::numeric*(v->>'pay')::numeric), 'TRY',
               round((v->>'fiyat')::numeric*(v->>'pay')::numeric / nullif(y.usdtry::numeric,0)), y.sermaye::numeric, round((v->>'pay')::numeric/nullif(y.sermaye::numeric,0),2),
               round((b.open*coalesce(y.close,b.close)/nullif(b.close,0))::numeric,4), coalesce(y.close,b.close)::numeric,
               round(coalesce(y.close,b.close)::numeric/nullif((v->>'fiyat')::numeric,0)-1,4), 'halkarz.com + EODHD (daily_bars) + İş Yatırım (sermaye, USDTRY)', substr(r.ay,5), now()
        from public.symbols s
        join lateral (select * from public.daily_bars d where d.symbol_id=s.id and d.date >= v_ilk order by d.date limit 1) b on true
        left join public.sirket_bilgi sb on sb.pazar='TR' and sb.code=s.code
        left join lateral (select close, usdtry, sermaye from public.tr_isy t where t.code=s.code and t.date = b.date) y on true
        where s.id=v_id
        on conflict (pazar, anahtar) do nothing;
        update public.ipo_istek set durum='bitti' where ay=r.ay; v_tr := v_tr+1;
      end if;
    exception when others then
      update public.ipo_istek set durum='hata' where ay=r.ay; v_hata := v_hata+1;
    end;
  end loop;
  return jsonb_build_object('nasdaq_satir',v_nq,'tr_yeni',v_tr,'tr_bekleyen',v_bek,'onar',v_onar,'hata',v_hata,
    'us_yeni', public.ipo_us_esle(), 'tr_bar', public.ipo_tr_bar_onar(), 'getiri', public.ipo_getiri_yenile(), 'pd_tr', public.ipo_pd_tr(),
    'detay_sirada', (select count(*) from public.ipo_istek where durum='bekliyor'));
end $_$;


--
-- Name: ipo_hz_ayikla(text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.ipo_hz_ayikla(p_html text) RETURNS jsonb
    LANGUAGE plpgsql IMMUTABLE
    AS $$
declare t text := regexp_replace(regexp_replace(coalesce(p_html,''), '<[^>]+>', ' ', 'g'), '\s+', ' ', 'g');
  m text[]; v jsonb := '{}';
  ay constant jsonb := '{"ocak":1,"şubat":2,"mart":3,"nisan":4,"mayıs":5,"haziran":6,"temmuz":7,"ağustos":8,"eylül":9,"ekim":10,"kasım":11,"aralık":12}';
begin
  m := regexp_match(t, 'Halka Arz Fiyatı/Aralığı : ([0-9.]+,[0-9]+|[0-9.]+) - ([0-9.]+,[0-9]+|[0-9.]+) TL');
  if m is not null then
    v := v || jsonb_build_object('fiyat_alt', replace(replace(m[1],'.',''),',','.')::numeric, 'fiyat_ust', replace(replace(m[2],'.',''),',','.')::numeric);
  else
    m := regexp_match(t, 'Halka Arz Fiyatı/Aralığı : ([0-9.]+,[0-9]+|[0-9.]+) TL');
    if m is not null then v := v || jsonb_build_object('fiyat', replace(replace(m[1],'.',''),',','.')::numeric); end if;
  end if;
  m := regexp_match(t, ' Pay : ([0-9.]+) Lot');
  if m is not null then v := v || jsonb_build_object('pay', replace(m[1],'.','')::numeric); end if;
  m := regexp_match(t, 'Bist Kodu : ([A-Z0-9]{3,6})');
  if m is not null then v := v || jsonb_build_object('kod', m[1]); end if;
  m := regexp_match(t, 'Pazar : (Yıldız Pazar|Ana Pazar|Alt Pazar|Gelişen İşletmeler Pazarı|Yakın İzleme Pazarı)');
  if m is not null then v := v || jsonb_build_object('pazar', m[1]); end if;
  m := regexp_match(t, 'Bist İlk İşlem Tarihi : ([0-9]{1,2}) ([A-Za-zÇĞİÖŞÜçğıöşü]+) ([0-9]{4})');
  if m is not null then v := v || jsonb_build_object('ilk_islem', make_date(m[3]::int, (ay->>lower(m[2]))::int, m[1]::int)); end if;
  m := regexp_match(t, 'Halka Arz Tarihi : ([^:]{1,40}) (Halka Arz Fiyatı|Fiili Dolaşım)');
  if m is not null then v := v || jsonb_build_object('arz_tarihi_metin', btrim(m[1])); end if;
  if t ~ 'Halka Arz Tarihi : [^:]{0,40}Kısmi Bölünme' then v := v || '{"bolunme":true}'; end if;
  return v;
end $$;


--
-- Name: ipo_istek_fire(integer, numeric); Type: PROCEDURE; Schema: public; Owner: -
--

CREATE PROCEDURE public.ipo_istek_fire(IN p_n integer, IN p_bekle numeric DEFAULT 1.5)
    LANGUAGE plpgsql
    AS $$
declare r record;
begin
  for r in select ay, kaynak from public.ipo_istek where durum='bekliyor' order by (kaynak='halkarz_detay'), ay limit p_n loop
    update public.ipo_istek set req = case r.kaynak
        when 'nasdaq' then net.http_get('https://api.nasdaq.com/api/ipo/calendar?date='||substr(r.ay,4), headers := '{"User-Agent":"Mozilla/5.0 (Windows NT 10.0; Win64; x64)","Accept":"application/json"}'::jsonb, timeout_milliseconds := 60000)
        when 'halkarz_yil' then net.http_get('https://halkarz.com/k/halka-arz/'||substr(r.ay,4)||'/', timeout_milliseconds := 60000)
        else net.http_get('https://halkarz.com/'||substr(r.ay,5)||'/', timeout_milliseconds := 60000) end,
      at = now(), durum = 'gonderildi' where ay = r.ay;
    commit;
    perform pg_sleep(p_bekle);
  end loop;
end $$;


--
-- Name: ipo_pd_tr(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.ipo_pd_tr() RETURNS integer
    LANGUAGE sql
    AS $$ with u as (update public.ipo i set piyasa_degeri=x.pd, pd_tarihi=x.date
   from (select distinct on (code) code, date, round(pd::numeric) pd from public.tr_isy where date >= current_date-14 and pd > 0 order by code, date desc) x
   where i.pazar='TR' and i.kod=x.code and (i.pd_tarihi is distinct from x.date) returning 1) select count(*)::int from u $$;


--
-- Name: ipo_tr_bar_onar(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.ipo_tr_bar_onar() RETURNS jsonb
    LANGUAGE plpgsql
    AS $$
-- 2026-12-16 (#54): EODHD bazı TR halka arzlarında ilk işlem gün(ler)ini vermiyor.
-- ipo.ilk_islem ile daily_bars'taki ilk bar arasındaki eksik günler İş Yatırım (tr_isy) ham verisinden eklenir.
-- Ölçek: fiyat ve adet hacim, eksik aralıktan sonraki ilk daily_bars barının tr_isy'ye oranıyla çarpılır (aynı ölçek).
-- Ardından adj_compute. Ayrıca ilk işlemden sonra düzeltilmiş fiyatta tr_isy'de olmayan |%25| üstü sıçrama veri_log'a yazılır (otomatik değişiklik yok).
declare r record; n_bar int := 0; n_sym int := 0; n_kir int := 0; m int;
begin
  for r in
    select i.kod, i.anahtar sid, i.ilk_islem, f.d1, f.c1 / nullif(y1.close,0) p_olcek,
           f.v1 / nullif(y1.vol_tl / nullif(coalesce(y1.aof, y1.close),0),0) v_olcek
    from public.ipo i
    cross join lateral (select b.date d1, b.close c1, b.volume v1 from public.daily_bars b where b.symbol_id=i.anahtar and b.date>=i.ilk_islem order by b.date limit 1) f
    join public.tr_isy y1 on y1.code=i.kod and y1.date=f.d1
    where i.pazar='TR' and f.d1 > i.ilk_islem and y1.close > 0
  loop
    insert into public.daily_bars(symbol_id, date, open, high, low, close, adj_close, volume, split_factor, adj_factor, vol_factor)
    select r.sid, y.date, case when y.high = y.low then y.close * r.p_olcek end, y.high * r.p_olcek, y.low * r.p_olcek, y.close * r.p_olcek, y.close * r.p_olcek,
           round(coalesce(y.vol_tl / nullif(coalesce(y.aof, y.close),0),0) * coalesce(r.v_olcek,1))::bigint, 1, 1, 1
    from public.tr_isy y
    where y.code=r.kod and y.date >= r.ilk_islem and y.date < r.d1 and y.close > 0 and extract(isodow from y.date) < 6
    on conflict (symbol_id, date) do nothing;
    get diagnostics m = row_count;
    if m > 0 then
      n_bar := n_bar + m; n_sym := n_sym + 1;
      perform public.adj_compute(r.sid);
      insert into public.veri_log(kapsam, code, symbol_id, date, sorun, islem, gerekce, durum, kanit)
      values ('TR', r.kod, r.sid, r.ilk_islem, 'İlk işlem gün(ler)i daily_bars''ta yok (EODHD)', m||' bar tr_isy''den eklendi, adj_compute',
              'ipo_tr_bar_onar: fiyat ve adet hacim sonraki barın ölçeğine çevrildi', 'bitti',
              jsonb_build_object('ilk_bar_onceki', r.d1, 'fiyat_olcek', r.p_olcek, 'hacim_olcek', r.v_olcek));
    end if;
  end loop;

  for r in
    with x as (
      select i.kod, b.symbol_id, b.date, b.close*b.adj_factor a, lag(b.close*b.adj_factor) over w pa, lag(b.date) over w pd, i.ilk_islem
      from public.ipo i join public.daily_bars b on b.symbol_id=i.anahtar
      where i.pazar='TR' and b.date >= greatest(i.ilk_islem, current_date - 120)
      window w as (partition by b.symbol_id order by b.date))
    select x.* from x
    join public.tr_isy y0 on y0.code=x.kod and y0.date=x.pd join public.tr_isy y1 on y1.code=x.kod and y1.date=x.date
    where x.pa > 0 and x.pd >= x.ilk_islem and abs(x.a/x.pa - 1) > 0.25 and abs(y1.close/nullif(y0.close,0) - 1) <= 0.25
      and not exists (select 1 from public.veri_log v where v.symbol_id=x.symbol_id and v.date=x.date and v.sorun like 'Ölçek kırılması%')
  loop
    insert into public.veri_log(kapsam, code, symbol_id, date, sorun, islem, durum, kanit)
    values ('TR', r.kod, r.symbol_id, r.date, 'Ölçek kırılması: düzeltilmiş fiyat |%25| üstü sıçradı, İş Yatırım ham fiyatı sıçramıyor', 'kontrol edilecek', 'acik',
            jsonb_build_object('onceki', r.pd, 'oran', round((r.a/r.pa)::numeric, 4)));
    n_kir := n_kir + 1;
  end loop;
  return jsonb_build_object('eklenen_bar', n_bar, 'hisse', n_sym, 'olcek_kirilmasi', n_kir);
end $$;


--
-- Name: ipo_us_esle(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.ipo_us_esle() RETURNS integer
    LANGUAGE plpgsql
    AS $_$
declare v_n int;
begin
  with n as (select * from public.ipo_nasdaq q where q.status='Priced' and q.price > 0 and q.priced_date >= current_date - 120
             and not exists (select 1 from public.ipo i where i.pazar='US' and i.kaynak_id=q.deal_id)),
  c as (select distinct on (n.deal_id) n.*, t.permaticker, t.name, t.exchange tex, t.sector, t.industry
        from n join public.sh_tickers2 t on t.permaticker in (
              select t1.permaticker from public.sh_tickers2 t1 where t1.ticker = n.ticker
              union select t1.permaticker from public.sh_tickers2 t1 where t1.isdelisted and t1.ticker like n.ticker||'%' and t1.ticker ~ ('^'||n.ticker||'[0-9]+$')
              union select t2.permaticker from public.sh_actions a join public.sh_tickers2 t2 on t2.ticker=a.ticker where a.action='tickerchangefrom' and a.contraticker=n.ticker)
        where t.firstpricedate between n.priced_date-3 and n.priced_date+15 and t.permaticker in (select permaticker from public.sh_q)
          and not exists (select 1 from public.ipo i where i.pazar='US' and i.anahtar=t.permaticker)
        order by n.deal_id, abs(t.firstpricedate-n.priced_date)),
  f as (select c.*, s.date d1, s.closeunadj::numeric k1, (s.open*s.closeunadj/nullif(s.close,0))::numeric a1,
          (select sharesbas::numeric from public.sh_fund fd where fd.permaticker=c.permaticker and fd.date >= s.date and fd.sharesbas>0 order by fd.date limit 1) pay
        from c join lateral (select * from public.sh_sep s where s.permaticker=c.permaticker and s.date >= c.priced_date order by s.date limit 1) s on true),
  i as (insert into public.ipo (pazar, anahtar, kod, arz_kodu, ad, borsa, sektor, endustri, arz_tarihi, ilk_islem, arz_fiyati, arz_adet, arz_tutari, para, arz_tutari_usd,
                               toplam_pay, halka_aciklik, ilk_acilis, ilk_kapanis, ilk_gun_getiri, kaynak, kaynak_id, guncelleme)
        select 'US', permaticker, (select ticker from public.sh_tickers2 x where x.permaticker=f.permaticker order by (not isdelisted) desc limit 1), ticker, name, tex, sector, industry,
               priced_date, d1, price, shares, amount, 'USD', amount, pay, round(shares/nullif(pay,0),4), round(a1,4), k1, round(k1/nullif(price,0)-1,4),
               'Nasdaq IPO takvimi + Sharadar', deal_id, now() from f
        on conflict (pazar, anahtar) do nothing returning 1)
  select count(*) into v_n from i;
  -- toplam payı sonradan gelenler
  update public.ipo i set toplam_pay=x.pay, halka_aciklik=round(i.arz_adet/x.pay,4), guncelleme=now()
  from (select i2.anahtar, (select sharesbas::numeric from public.sh_fund fd where fd.permaticker=i2.anahtar and fd.date >= i2.ilk_islem and fd.sharesbas>0 order by fd.date limit 1) pay
        from public.ipo i2 where i2.pazar='US' and i2.toplam_pay is null) x
  where i.pazar='US' and i.anahtar=x.anahtar and x.pay is not null;
  return v_n;
end $_$;


--
-- Name: k8_tick(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.k8_tick() RETURNS void
    LANGUAGE plpgsql
    SET statement_timeout TO '0'
    AS $_$
declare ua text := (select value from runner_settings where key='sec_ua'); r record; j jsonb; d text; t text;
begin
 -- adım 1: index.json
 for r in select k.cik, k.accession, k.req1, h.status_code, h.content from k8_doc k join net._http_response h on h.id=k.req1 where k.st1 is null loop
  if r.status_code=200 and r.content ~ '^\s*\{' then
   j := r.content::jsonb->'directory'->'item';
   select x->>'name' into d from jsonb_array_elements(j) x where x->>'name' ~* 'ex-?99|dex99' and x->>'name' ~* '\.(htm|html|txt)$' order by x->>'name' limit 1;
   if d is null then
     select x->>'name' into d from jsonb_array_elements(j) x where x->>'name' ~* '\.(htm|html)$' and x->>'name' !~* 'index|^R[0-9]+\.htm' order by (x->>'size')::int desc nulls last limit 1;
   end if;
   update k8_doc set st1=200, doc=d, done=(d is null) where cik=r.cik and accession=r.accession;
  elsif (r.status_code=429 or r.status_code>=500 or r.status_code is null) and (select tries from k8_doc where cik=r.cik and accession=r.accession)<5 then
   update k8_doc set req1=null, tries=tries+1 where cik=r.cik and accession=r.accession;
  else
   update k8_doc set st1=coalesce(r.status_code,0), done=true where cik=r.cik and accession=r.accession;
  end if;
  delete from net._http_response where id=r.req1;
 end loop;
 -- adım 2: belge
 for r in select k.cik, k.accession, k.req2, h.status_code, h.content from k8_doc k join net._http_response h on h.id=k.req2 where k.st2 is null loop
  if r.status_code=200 then
   t := regexp_replace(r.content, '(?is)<(script|style)[^>]*>.*?</\1>', ' ', 'g');
   t := regexp_replace(t, '<[^>]+>', ' ', 'g');
   t := replace(replace(replace(replace(replace(t,'&nbsp;',' '),'&#160;',' '),'&amp;','&'),'&#8217;',''''),'&#8220;','"');
   t := regexp_replace(t, '&#?[a-z0-9]+;', ' ', 'gi');
   t := regexp_replace(t, '\s+', ' ', 'g');
   update k8_doc set st2=200, txt=left(trim(t),2500), done=true where cik=r.cik and accession=r.accession;
  elsif (r.status_code=429 or r.status_code>=500 or r.status_code is null) and (select tries from k8_doc where cik=r.cik and accession=r.accession)<5 then
   update k8_doc set req2=null, tries=tries+1 where cik=r.cik and accession=r.accession;
  else
   update k8_doc set st2=coalesce(r.status_code,0), done=true where cik=r.cik and accession=r.accession;
  end if;
  delete from net._http_response where id=r.req2;
 end loop;
 -- yeni istekler (en fazla 3)
 update k8_doc k set req2 = net.http_get('https://www.sec.gov/Archives/edgar/data/'||k.cik||'/'||replace(k.accession,'-','')||'/'||k.doc, headers:=jsonb_build_object('User-Agent',ua))
  where (k.cik,k.accession) in (select cik,accession from k8_doc where st1=200 and doc is not null and req2 is null and not done limit 2);
 update k8_doc k set req1 = net.http_get('https://www.sec.gov/Archives/edgar/data/'||k.cik||'/'||replace(k.accession,'-','')||'/index.json', headers:=jsonb_build_object('User-Agent',ua))
  where (k.cik,k.accession) in (select cik,accession from k8_doc where req1 is null and not done limit 1);
 if not exists (select 1 from k8_doc where not done) then perform cron.unschedule('k8'); end if;
end $_$;


--
-- Name: kap_get(text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.kap_get(path text) RETURNS bigint
    LANGUAGE sql
    AS $$
select net.http_get(url:='https://apigwdev.mkk.com.tr/api/vyk'||path, headers:=jsonb_build_object('Accept','application/json','Authorization','Basic '||replace(encode(convert_to((select value from runner_settings where key='kap_api_key')||':'||(select value from runner_settings where key='kap_api_secret'),'UTF8'),'base64'),E'\n','')), timeout_milliseconds:=60000) $$;


--
-- Name: kazanc_bulten_yukle(text, integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.kazanc_bulten_yukle(p text, p_asama integer DEFAULT 1) RETURNS integer
    LANGUAGE plpgsql
    AS $$
declare n int;
begin
  insert into kazanc_bulten_istek(permaticker, cik, d0d, et, accession, asama, adim, durum)
  select split_part(x,',',1)::bigint, split_part(x,',',2)::bigint, split_part(x,',',3)::date,
         replace(split_part(x,',',4),'T',' ')::timestamp, nullif(split_part(x,',',5),''), p_asama,
         case when nullif(split_part(x,',',5),'') is null then 'acc_ara' else 'index' end, 'bekliyor'
  from unnest(string_to_array(p, ';')) x where x <> ''
  on conflict (permaticker, d0d) do update set cik = excluded.cik, et = excluded.et, accession = coalesce(kazanc_bulten_istek.accession, excluded.accession);
  get diagnostics n = row_count;
  return n;
end $$;


--
-- Name: kazanc_collect(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.kazanc_collect() RETURNS jsonb
    LANGUAGE plpgsql
    AS $$
declare n_ok int := 0; n_err int := 0; n_yeni int := 0; r record; j jsonb; m int;
begin
  for r in select q.cik, q.permaticker, h.status_code, h.content, h.error_msg
           from kazanc_istek q join net._http_response h on h.id = q.req and h.created >= q.at - interval '2 minutes'
           where q.durum = 'gonderildi' loop
    begin
      if r.status_code = 200 and left(r.content,1) = '{' then
        j := r.content::jsonb->'filings'->'recent';
        insert into kazanc_8k(acc, cik, permaticker, form, dosya_gunu, kabul, maddeler)
        select j->'accessionNumber'->>(i::int-1), r.cik, r.permaticker, f, (j->'filingDate'->>(i::int-1))::date,
               (j->'acceptanceDateTime'->>(i::int-1))::timestamptz, j->'items'->>(i::int-1)
        from jsonb_array_elements_text(j->'form') with ordinality t(f,i)
        where f in ('8-K','8-K/A') and (j->'items'->>(i::int-1)) like '%2.02%'
          and (j->'filingDate'->>(i::int-1))::date >= current_date - 400
        on conflict (acc) do nothing;
        get diagnostics m = row_count; n_yeni := n_yeni + m;
        update kazanc_istek set durum = 'bitti' where cik = r.cik; n_ok := n_ok + 1;
      else
        update kazanc_istek set durum = 'hata', hata = coalesce(r.status_code::text,'')||' '||coalesce(left(r.error_msg,80),'') where cik = r.cik; n_err := n_err + 1;
      end if;
    exception when others then
      update kazanc_istek set durum = 'hata', hata = left(sqlerrm,200) where cik = r.cik; n_err := n_err + 1;
    end;
  end loop;
  return jsonb_build_object('ok', n_ok, 'hata', n_err, 'yeni_kayit', n_yeni, 'toplam', (select count(*) from kazanc_8k), 'son_kabul', (select max(kabul) from kazanc_8k));
end $$;


--
-- Name: kazanc_fire(boolean); Type: PROCEDURE; Schema: public; Owner: -
--

CREATE PROCEDURE public.kazanc_fire(IN p_yalniz_hata boolean DEFAULT false)
    LANGUAGE plpgsql
    AS $$
declare ua text; r record; i int := 0;
begin
  select value into ua from runner_settings where key = 'sec_ua';
  if ua is null then raise exception 'runner_settings.sec_ua tanımlı değil'; end if;
  if not p_yalniz_hata then
    insert into kazanc_istek(cik, permaticker, durum)
    select distinct on (u.cik) u.cik, u.permaticker, 'bekliyor' from us_univ u
    where u.year = (select max(year) from us_univ) and u.cikis is null and u.tier in ('micro','small','mid','sp500') and u.cik is not null
    order by u.cik
    on conflict (cik) do update set permaticker = excluded.permaticker, durum = 'bekliyor', req = null, hata = null;
    commit;
  end if;
  for r in select cik from kazanc_istek where durum = case when p_yalniz_hata then 'hata' else 'bekliyor' end order by cik loop
    update kazanc_istek set req = net.http_get('https://data.sec.gov/submissions/CIK'||lpad(r.cik::text,10,'0')||'.json',
        headers := jsonb_build_object('User-Agent', ua), timeout_milliseconds := 30000), at = now(), durum = 'gonderildi', hata = null
    where cik = r.cik;
    i := i + 1;
    if i % 8 = 0 then commit; perform pg_sleep(1.1); end if;
  end loop;
  commit;
end $$;


--
-- Name: kazanc_fire2(boolean, integer, boolean); Type: PROCEDURE; Schema: public; Owner: -
--

CREATE PROCEDURE public.kazanc_fire2(IN p_hata boolean DEFAULT false, IN p_max integer DEFAULT 600, IN p_sifirla boolean DEFAULT false)
    LANGUAGE plpgsql
    AS $$
-- kazanc_fire'ın parçalı hali: her çağrı en çok p_max istek (cron 2 dk zaman aşımı); p_sifirla yalnız ilk çağrıda
declare ua text; r record; i int := 0;
begin
  select value into ua from runner_settings where key = 'sec_ua';
  if ua is null then raise exception 'runner_settings.sec_ua tanımlı değil'; end if;
  if p_sifirla then
    insert into kazanc_istek(cik, permaticker, durum)
    select distinct on (u.cik) u.cik, u.permaticker, 'bekliyor' from us_univ u
    where u.year = (select max(year) from us_univ) and u.cikis is null and u.tier in ('micro','small','mid','sp500') and u.cik is not null
    order by u.cik
    on conflict (cik) do update set permaticker = excluded.permaticker, durum = 'bekliyor', req = null, hata = null;
    commit;
  end if;
  for r in select cik from kazanc_istek where durum = case when p_hata then 'hata' else 'bekliyor' end order by cik limit p_max loop
    update kazanc_istek set req = net.http_get('https://data.sec.gov/submissions/CIK'||lpad(r.cik::text,10,'0')||'.json',
        headers := jsonb_build_object('User-Agent', ua), timeout_milliseconds := 30000), at = now(), durum = 'gonderildi', hata = null
    where cik = r.cik;
    i := i + 1;
    if i % 8 = 0 then commit; perform pg_sleep(1.1); end if;
  end loop;
  commit;
end $$;


--
-- Name: kb_acc_yukle(text, integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.kb_acc_yukle(p text, p_asama integer) RETURNS jsonb
    LANGUAGE plpgsql
    AS $$
-- 'permaticker,cik,YYMMDD,accession;…' → accession'ı bilinen olaylar doğrudan index adımına
declare n int; n_var int; n_l int;
begin
  create temp table _a on commit drop as
  select split_part(x,',',1)::bigint pt, split_part(x,',',2)::bigint cik, to_date(split_part(x,',',3),'YYMMDD') d, split_part(x,',',4) acc
  from unnest(string_to_array(p, ';')) x where x <> '';
  select count(*) into n_l from _a;
  select count(*) into n_var from _a where exists (select 1 from kazanc_bulten b where b.accession = _a.acc and b.durum = 'tamam');
  insert into kazanc_bulten_istek(permaticker, d0d, cik, accession, asama, adim, url, durum, deneme)
  select distinct on (a.acc) a.pt, a.d, a.cik, a.acc, p_asama, 'index',
         'https://www.sec.gov/Archives/edgar/data/'||a.cik||'/'||replace(a.acc,'-','')||'/'||a.acc||'-index.htm', 'bekliyor', 0
  from _a a where not exists (select 1 from kazanc_bulten b where b.accession = a.acc and b.durum = 'tamam')
  order by a.acc, a.pt
  on conflict (permaticker, d0d) do nothing;
  get diagnostics n = row_count;
  return jsonb_build_object('liste', n_l, 'zaten_var', n_var, 'kuyruga', n);
end $$;


--
-- Name: kb_aralik(text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.kb_aralik(s text) RETURNS numeric[]
    LANGUAGE plpgsql IMMUTABLE
    AS $_$
declare m text[]; v numeric[] := '{}'; a numeric; b numeric;
begin
  for m in select regexp_matches(s, '\$?\s?(\d[\d,]*\.?\d*)\s*(million|billion|%)?\s*(?:to|-|–|and)\s*\$?\s?(\d[\d,]*\.?\d*)\s*(million|billion|%)?', 'gi') loop
    begin a := replace(m[1], ',', '')::numeric; b := replace(m[3], ',', '')::numeric; exception when others then continue; end;
    if b < a or b > a * 3 then continue; end if;
    v := v || a || b;
    exit when array_length(v,1) >= 4;
  end loop;
  return v;
end $_$;


--
-- Name: kb_ath_d0d(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.kb_ath_d0d() RETURNS integer
    LANGUAGE plpgsql
    AS $$
-- aşama 4: kazanc_bulten.d0d = tepki günü (kabul NY 16:00 sonrası → sonraki işlem günü)
declare n int;
begin
  with a as (select b.accession, b.permaticker, k.kabul,
                    (select min(s.date) from sh_sep s where s.permaticker = b.permaticker
                      and s.date >= case when k.kabul::time >= time '16:00' then k.kabul::date + 1 else k.kabul::date end
                      and s.date <= k.kabul::date + 10) t
             from kazanc_bulten b join kazanc_bulten_istek q on q.accession = b.accession and q.asama = 4
             join kazanc_bulten_8k k on k.accession = b.accession)
  update kazanc_bulten b set d0d = a.t from a where a.accession = b.accession and a.t is not null and b.d0d is distinct from a.t;
  get diagnostics n = row_count;
  return n;
end $$;


--
-- Name: kb_ath_ekle(integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.kb_ath_ekle(p_gun integer DEFAULT 14) RETURNS jsonb
    LANGUAGE plpgsql
    SET search_path TO 'public'
    AS $$
-- ATH + bilanço: small/mid/S&P 500 (us_univ güncel yıl), 8-K (not /A) madde 2.02, bilanço günü t (NY 16:00+ → ertesi işlem günü),
-- t..t+3 işlem gününde ATH kırılımı: close > önceki tüm kapanışların en yükseği, önceki zirve >= 63 işlem günü önce, >= 252 gün geçmiş.
declare yr int := case when extract(month from current_date) >= 6 then extract(year from current_date)::int else extract(year from current_date)::int - 1 end;
  n_olay int; n_yeni int; n_bul int; n_tekrar int;
begin
  create temp table _ev on commit drop as
  select distinct k.permaticker, k.cik, k.acc, (k.kabul at time zone 'America/New_York') kabul_ny
  from kazanc_8k k
  where k.form = '8-K' and k.maddeler like '%2.02%' and k.kabul >= now() - make_interval(days => p_gun)
    and exists (select 1 from us_univ u where u.permaticker = k.permaticker and u.year = yr and u.cikis is null and u.tier in ('small','mid','sp500'));

  create temp table _t on commit drop as
  select e.*, t.date t
  from _ev e
  join lateral (select s.date from sh_sep s where s.permaticker = e.permaticker and s.close > 0
                and s.date >= case when e.kabul_ny::time >= time '16:00' then e.kabul_ny::date + 1 else e.kabul_ny::date end
                order by s.date limit 1) t on true;
  -- t öncesi zirve (m), zirve günü (zd) ve geçmiş gün sayısı (n)
  create temp table _m on commit drop as
  select t.*, m.m, m.n, (select s.date from sh_sep s where s.permaticker = t.permaticker and s.date < t.t and s.close = m.m order by s.date desc limit 1) zd
  from _t t join lateral (select max(s.close) m, count(*) n from sh_sep s where s.permaticker = t.permaticker and s.date < t.t and s.close > 0) m on true;
  -- t..t+3 arasında zirveyi ilk geçen gün
  create temp table _y on commit drop as
  select m.permaticker, m.cik, m.acc, m.kabul_ny, m.t, b.date kirilim
  from _m m
  join lateral (select c.date, c.close from (select s.date, s.close from sh_sep s where s.permaticker = m.permaticker and s.date >= m.t and s.close > 0 order by s.date limit 4) c
                where c.close > m.m order by c.date limit 1) b on true
  where m.m is not null
    and m.n + (select count(*) from sh_sep s where s.permaticker = m.permaticker and s.date >= m.t and s.date < b.date and s.close > 0) >= 252
    and (select count(*) from sh_sep s where s.permaticker = m.permaticker and s.date > m.zd and s.date <= b.date and s.close > 0) >= 63;
  select count(*) into n_olay from _y;

  insert into kazanc_bulten_istek(permaticker, d0d, cik, et, accession, asama, adim, url, durum, deneme)
  select y.permaticker, y.t, y.cik, y.kabul_ny, y.acc, 6, 'index',
         'https://www.sec.gov/Archives/edgar/data/'||y.cik||'/'||replace(y.acc,'-','')||'/'||y.acc||'-index.htm', 'bekliyor', 0
  from _y y where not exists (select 1 from kazanc_bulten b where b.accession = y.acc)
  on conflict (permaticker, d0d) do nothing;
  get diagnostics n_yeni = row_count;

  update kazanc_bulten_istek set durum = 'bekliyor', deneme = 0, req = null, hata = null
  where asama = 6 and durum = 'hata' and current_date - d0d <= 6;
  get diagnostics n_tekrar = row_count;
  with b as (update kazanc_bulten_istek q set adim = 'bitti', durum = 'bulunamadi'
             where q.asama = 6 and q.durum = 'hata' and current_date - q.d0d > 6 returning q.*)
  insert into kazanc_bulten(accession, cik, permaticker, d0d, durum, indirildi)
  select accession, cik, permaticker, d0d, 'bulunamadi', now() from b
  on conflict (accession) do update set durum = 'bulunamadi', indirildi = now() where kazanc_bulten.durum <> 'tamam';
  get diagnostics n_bul = row_count;

  if n_yeni > 0 or n_bul > 0 then
    insert into veri_log(at, kapsam, code, sorun, kanit, islem, gerekce, durum)
    values (now(), 'kazanc_bulten', 'ath_gece', 'ATH + bilanço olayları için bülten kuyruğu',
            jsonb_build_object('olay', n_olay, 'kuyruga', n_yeni, 'tekrar', n_tekrar, 'bulunamadi', n_bul), 'kazanc_bulten_istek asama 6', 'gece işi', 'tamam');
  end if;
  return jsonb_build_object('olay', n_olay, 'kuyruga', n_yeni, 'tekrar', n_tekrar, 'bulunamadi', n_bul);
end $$;


--
-- Name: kb_ath_yukle(text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.kb_ath_yukle(p text) RETURNS jsonb
    LANGUAGE plpgsql
    AS $$
declare n int; n_var int; n_cik int;
begin
  create temp table _l on commit drop as
  select split_part(x,',',1)::bigint pt, case when length(split_part(x,',',2)) = 6 then to_date(split_part(x,',',2), 'YYMMDD') else split_part(x,',',2)::date end bg from unnest(string_to_array(p, ';')) x where x <> '';
  select count(*) into n_var from _l l where exists (select 1 from kazanc_bulten b where b.permaticker = l.pt and b.d0d between l.bg and l.bg + 4 and b.durum = 'tamam');
  select count(*) into n_cik from _l l where not exists (select 1 from sh_tickers2 t where t.permaticker = l.pt and t.cik is not null);
  insert into kazanc_bulten_istek(permaticker, d0d, cik, et, asama, adim, durum, deneme)
  select l.pt, l.bg, (select t.cik from sh_tickers2 t where t.permaticker = l.pt and t.cik is not null limit 1), null, 4, 'acc_ara', 'bekliyor', 0
  from _l l
  where not exists (select 1 from kazanc_bulten b where b.permaticker = l.pt and b.d0d between l.bg and l.bg + 4 and b.durum = 'tamam')
    and exists (select 1 from sh_tickers2 t where t.permaticker = l.pt and t.cik is not null)
  on conflict (permaticker, d0d) do nothing;
  get diagnostics n = row_count;
  return jsonb_build_object('liste', (select count(*) from _l), 'zaten_var', n_var, 'cik_yok', n_cik, 'kuyruga', n);
end $$;


--
-- Name: kb_collect(integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.kb_collect(p_max integer DEFAULT 400) RETURNS jsonb
    LANGUAGE plpgsql
    AS $_$
declare r record; j jsonb; rj jsonb; v_cells text[]; v_type text; v_href text; v_fn text; v_doc text; v_met text;
        v_ne int; v_nd int; v_acc text; n_s int := 0; n_i int := 0; n_e int := 0; v_row text; v_best int; v_seq int;
begin
  -- submissions sayfaları
  for r in select s.cik, s.sayfa, h.status_code, h.content from kazanc_bulten_sub s
           join net._http_response h on h.id = s.req and h.created >= s.at - interval '2 minutes'
           where s.durum = 'gonderildi' loop
    begin
      if r.status_code = 200 and left(r.content,1) = '{' then
        j := r.content::jsonb;
        rj := case when r.sayfa = 'ana' then j->'filings'->'recent' else j end;
        insert into kazanc_bulten_8k(cik, accession, form, kabul, maddeler)
        select r.cik, rj->'accessionNumber'->>(i::int-1), f,
               ((rj->'acceptanceDateTime'->>(i::int-1))::timestamptz at time zone 'America/New_York'), rj->'items'->>(i::int-1)
        from jsonb_array_elements_text(rj->'form') with ordinality t(f,i)
        where f in ('8-K','8-K/A')
        on conflict (accession) do nothing;
        if r.sayfa = 'ana' then
          insert into kazanc_bulten_sub(cik, sayfa, durum)
          select r.cik, f->>'name', 'bekliyor' from jsonb_array_elements(coalesce(j->'filings'->'files','[]'::jsonb)) f
          where exists (select 1 from kazanc_bulten_istek q where q.cik = r.cik and q.adim = 'acc_ara'
                        and coalesce(q.et::date, q.d0d) between (f->>'filingFrom')::date - 3 and (f->>'filingTo')::date + 3)
          on conflict do nothing;
        end if;
        update kazanc_bulten_sub set durum = 'bitti' where cik = r.cik and sayfa = r.sayfa;
      else
        update kazanc_bulten_sub set durum = 'hata', deneme = coalesce(deneme,0) + 1 where cik = r.cik and sayfa = r.sayfa;
        n_e := n_e + 1;
      end if;
      n_s := n_s + 1;
    exception when others then
      update kazanc_bulten_sub set durum = 'hata', deneme = coalesce(deneme,0) + 1 where cik = r.cik and sayfa = r.sayfa;
      n_e := n_e + 1;
    end;
  end loop;

  -- index ve belge yanıtları
  for r in select q.permaticker, q.d0d, q.cik, q.accession, q.adim, q.belge_adi, h.status_code, h.content
           from kazanc_bulten_istek q join net._http_response h on h.id = q.req and h.created >= q.at - interval '2 minutes'
           where q.durum = 'gonderildi' limit p_max loop
    begin
      if r.status_code <> 200 or r.content is null then
        update kazanc_bulten_istek set durum = 'hata', deneme = coalesce(deneme,0) + 1, hata = 'http '||coalesce(r.status_code::text,'?')
        where permaticker = r.permaticker and d0d = r.d0d;
        n_e := n_e + 1;
      elsif r.adim = 'index' then
        v_doc := null; v_fn := null; v_best := 99; v_seq := 0;
        for v_row in select (regexp_matches(r.content, '<tr(.*?)</tr>', 'gi'))[1] loop
          v_cells := array(select regexp_replace((regexp_matches(v_row, '<td(.*?)</td>', 'gi'))[1], '^[^>]*>', ''));
          if array_length(v_cells,1) >= 4 then
            v_type := upper(trim(regexp_replace(v_cells[4], '<[^>]*>', '', 'g')));
            v_href := substring(v_cells[3] from 'href="([^"]+)"');
            v_seq := v_seq + 1;
            if v_href is not null and v_type ~ '^EX-99' and v_href !~* '\.(pdf|jpg|jpeg|gif|png|zip|xls|xlsx)$' then
              if v_type ~ '^EX-99\.0*1$' and v_best > 1 then
                v_best := 1; v_doc := v_href; 
              elsif v_best > 2 then
                v_best := 2; v_doc := v_href;
              end if;
            end if;
          end if;
        end loop;
        if v_doc is not null then
          v_doc := regexp_replace(v_doc, '^/ix\?doc=', '');
          if v_doc !~* '^https?://' then v_doc := 'https://www.sec.gov'||v_doc; end if;
          v_fn := regexp_replace(v_doc, '^.*/', '');
          update kazanc_bulten_istek set adim = 'belge', url = v_doc, belge_adi = v_fn, durum = 'bekliyor', req = null, deneme = 0, hata = null
          where permaticker = r.permaticker and d0d = r.d0d;
        else
          insert into kazanc_bulten(accession, cik, permaticker, d0d, belge_adi, metin, karakter, durum, indirildi)
          values (r.accession, r.cik, r.permaticker, r.d0d, null, null, null, 'ek_yok', now())
          on conflict (accession) do update set cik = excluded.cik, permaticker = excluded.permaticker, d0d = excluded.d0d,
            belge_adi = null, metin = null, karakter = null, durum = 'ek_yok', indirildi = now();
          update kazanc_bulten_istek set adim = 'bitti', durum = 'ek_yok' where permaticker = r.permaticker and d0d = r.d0d;
        end if;
        n_i := n_i + 1;
      elsif r.adim = 'belge' then
        v_met := public.kb_duz(r.content, r.belge_adi ~* '\.txt$');
        insert into kazanc_bulten(accession, cik, permaticker, d0d, belge_adi, metin, karakter, durum, indirildi)
        values (r.accession, r.cik, r.permaticker, r.d0d, r.belge_adi, v_met, char_length(v_met), 'tamam', now())
        on conflict (accession) do update set cik = excluded.cik, permaticker = excluded.permaticker, d0d = excluded.d0d,
          belge_adi = excluded.belge_adi, metin = excluded.metin, karakter = excluded.karakter, durum = 'tamam', indirildi = now();
        update kazanc_bulten_istek set adim = 'bitti', durum = 'tamam' where permaticker = r.permaticker and d0d = r.d0d;
        n_i := n_i + 1;
      end if;
    exception when others then
      update kazanc_bulten_istek set durum = 'hata', deneme = coalesce(deneme,0) + 1, hata = left(sqlerrm,200)
      where permaticker = r.permaticker and d0d = r.d0d;
      n_e := n_e + 1;
    end;
  end loop;

  -- zaman aşımı (yanıt 10 dk'da gelmediyse)
  update kazanc_bulten_sub s set durum = 'hata', deneme = coalesce(deneme,0) + 1
  where s.durum = 'gonderildi' and s.at < now() - interval '10 minutes'
    and not exists (select 1 from net._http_response h where h.id = s.req and h.created >= s.at - interval '2 minutes');
  update kazanc_bulten_istek q set durum = 'hata', deneme = coalesce(deneme,0) + 1, hata = 'zaman aşımı'
  where q.durum = 'gonderildi' and q.at < now() - interval '10 minutes'
    and not exists (select 1 from net._http_response h where h.id = q.req and h.created >= q.at - interval '2 minutes');

  -- yeniden deneme (en çok 3)
  update kazanc_bulten_sub set durum = 'bekliyor', req = null where durum = 'hata' and coalesce(deneme,0) < 3;
  update kazanc_bulten_istek set durum = 'bekliyor', req = null where durum = 'hata' and coalesce(deneme,0) < 3 and adim in ('index','belge');

  -- accession eşleştirme (CIK'in tüm sayfaları bitince)
  for r in select q.* from kazanc_bulten_istek q
           where q.adim = 'acc_ara'
             and exists (select 1 from kazanc_bulten_sub s where s.cik = q.cik)
             and not exists (select 1 from kazanc_bulten_sub s where s.cik = q.cik and s.durum in ('bekliyor','gonderildi','hata')) loop
    if r.et is null then
      -- aşama 4 (ATH listesi): d0d = 8-K günü; önce aynı gün, yoksa bir önceki gün, tek 2.02 dosyası
      select count(*) into v_ne from kazanc_bulten_8k k where k.cik = r.cik and k.kabul::date = r.d0d and k.maddeler like '%2.02%';
      select count(*) into v_nd from kazanc_bulten_8k k where k.cik = r.cik and k.kabul::date = r.d0d - 1 and k.maddeler like '%2.02%';
      v_acc := null;
      if v_ne = 1 then select accession into v_acc from kazanc_bulten_8k k where k.cik = r.cik and k.kabul::date = r.d0d and k.maddeler like '%2.02%';
      elsif v_ne = 0 and v_nd = 1 then select accession into v_acc from kazanc_bulten_8k k where k.cik = r.cik and k.kabul::date = r.d0d - 1 and k.maddeler like '%2.02%';
      end if;
    else
    select count(*) into v_ne from kazanc_bulten_8k k where k.cik = r.cik and k.kabul = r.et and k.maddeler like '%2.02%';
    select count(*) into v_nd from kazanc_bulten_8k k where k.cik = r.cik and k.kabul::date = r.et::date and k.maddeler like '%2.02%';
    v_acc := null;
    if v_ne = 1 then
      select accession into v_acc from kazanc_bulten_8k k where k.cik = r.cik and k.kabul = r.et and k.maddeler like '%2.02%';
    elsif v_ne = 0 and v_nd = 1 then
      select accession into v_acc from kazanc_bulten_8k k where k.cik = r.cik and k.kabul::date = r.et::date and k.maddeler like '%2.02%';
    end if;
    end if;
    if v_acc is not null then
      update kazanc_bulten_istek set accession = v_acc, adim = 'index', durum = 'bekliyor', req = null, deneme = 0,
        url = 'https://www.sec.gov/Archives/edgar/data/'||r.cik||'/'||replace(v_acc,'-','')||'/'||v_acc||'-index.htm',
        hata = case when v_ne = 1 then 'tam_saat' else 'ayni_gun' end
      where permaticker = r.permaticker and d0d = r.d0d;
    else
      insert into kazanc_bulten(accession, cik, permaticker, d0d, durum, indirildi)
      values ('yok-'||r.cik||'-'||r.d0d, r.cik, r.permaticker, r.d0d, 'bulunamadi', now())
      on conflict (accession) do update set durum = 'bulunamadi', indirildi = now();
      update kazanc_bulten_istek set adim = 'bitti', durum = 'bulunamadi', hata = 'tam='||v_ne||' gun='||v_nd
      where permaticker = r.permaticker and d0d = r.d0d;
    end if;
  end loop;

  return jsonb_build_object('sayfa', n_s, 'istek', n_i, 'hata', n_e,
    'kalan', (select count(*) from kazanc_bulten_istek where adim <> 'bitti'),
    'bekleyen_sayfa', (select count(*) from kazanc_bulten_sub where durum in ('bekliyor','gonderildi')));
end $_$;


--
-- Name: kb_duz(text, boolean); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.kb_duz(h text, p_txt boolean DEFAULT false) RETURNS text
    LANGUAGE plpgsql
    AS $_$
declare t text; v_out text;
begin
  if h is null then return null; end if;
  t := replace(h, E'\r', '');
  t := regexp_replace(t, '<DOCUMENT>.*?<TEXT>', '', 'i');
  if not p_txt then
    t := regexp_replace(t, '<!--.*?-->', ' ', 'g');
    t := regexp_replace(t, '<script.*?</script>', ' ', 'gi');
    t := regexp_replace(t, '<style.*?</style>', ' ', 'gi');
    t := regexp_replace(t, '<head[ >].*?</head>', ' ', 'gi');
    t := regexp_replace(t, '<ix:header.*?</ix:header>', ' ', 'gi');
    t := regexp_replace(t, '\s+', ' ', 'g');
    t := regexp_replace(t, '</t[dh]\s*>', E'\t', 'gi');
    t := regexp_replace(t, '<\s*/?\s*(br|p|div|tr|li|h[1-6]|table|hr|ul|ol|center|blockquote|pre)\M[^>]*>', E'\n', 'gi');
    t := regexp_replace(t, '<[^>]*>', '', 'g');
  else
    t := regexp_replace(t, '<\s*/?\s*(PAGE|DOCUMENT|TYPE|SEQUENCE|FILENAME|DESCRIPTION|TEXT|S|C|CAPTION|FN|TABLE)\M[^>]*>', E'\n', 'gi');
  end if;
  t := public.kb_entity(t);
  t := replace(replace(replace(t, chr(160), ' '), chr(8203), ''), chr(65279), '');
  with l as (
    select i, case when p_txt then trim(regexp_replace(regexp_replace(x, E'\t', ' ', 'g'), ' {3,}', ' | ', 'g'))
                   else array_to_string(array(select trim(regexp_replace(c, ' +', ' ', 'g')) from unnest(string_to_array(x, E'\t')) c where trim(c) <> ''), ' | ') end y
    from unnest(string_to_array(t, E'\n')) with ordinality u(x, i)
  ), l2 as (
    select i, regexp_replace(regexp_replace(regexp_replace(regexp_replace(y, '\$ \| ', '$', 'g'), ' \| %', '%', 'g'), ' \| \)', ')', 'g'), '\( \| ', '(', 'g') y from l
    where y <> '' and y !~* '^[-–— ]*(page[ ]*)?[0-9]{1,3}([ ]*(of|/)[ ]*[0-9]{1,3})?[-–— ]*$'
  ), l3 as (
    select i, y, count(*) over (partition by y) k, row_number() over (partition by y order by i) rn from l2
  )
  select string_agg(y, E'\n' order by i) into v_out from l3
  where not (k >= 3 and rn > 1 and y !~ '[0-9]' and char_length(y) >= 4);
  return v_out;
end $_$;


--
-- Name: kb_entity(text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.kb_entity(t text) RETURNS text
    LANGUAGE plpgsql IMMUTABLE
    AS $$
declare m text; v_code int;
begin
  if t is null or position('&' in t) = 0 then return t; end if;
  for m in select distinct (regexp_matches(t, '&#([xX]?[0-9A-Fa-f]{1,7});', 'g'))[1] loop
    begin
      if m ~* '^x' then v_code := ('x'||lpad(substr(m,2),8,'0'))::bit(32)::int; else v_code := m::int; end if;
      t := replace(t, '&#'||m||';', case when v_code in (160, 8194, 8195, 8201, 8239) then ' '
                                          when v_code in (8203, 8204, 8205, 65279) then ''
                                          when v_code between 32 and 1114111 and v_code not between 55296 and 57343 then chr(v_code)
                                          when v_code in (9,10) then chr(v_code) else ' ' end);
    exception when others then null;
    end;
  end loop;
  t := replace(replace(replace(replace(replace(t, '&nbsp;', ' '), '&ensp;', ' '), '&emsp;', ' '), '&thinsp;', ' '), '&zwsp;', '');
  t := replace(replace(replace(replace(t, '&lt;', '<'), '&gt;', '>'), '&quot;', '"'), '&apos;', '''');
  t := replace(replace(replace(replace(t, '&rsquo;', '’'), '&lsquo;', '‘'), '&rdquo;', '”'), '&ldquo;', '“');
  t := replace(replace(replace(replace(t, '&mdash;', '—'), '&ndash;', '–'), '&bull;', '•'), '&middot;', '·');
  t := replace(replace(replace(replace(t, '&reg;', '®'), '&trade;', '™'), '&copy;', '©'), '&hellip;', '…');
  t := replace(replace(replace(replace(t, '&cent;', '¢'), '&euro;', '€'), '&pound;', '£'), '&sect;', '§');
  t := replace(replace(replace(replace(t, '&deg;', '°'), '&frac12;', '½'), '&frac14;', '¼'), '&frac34;', '¾');
  t := replace(replace(t, '&yen;', '¥'), '&amp;', '&');
  return t;
end $$;


--
-- Name: kb_fire(integer); Type: PROCEDURE; Schema: public; Owner: -
--

CREATE PROCEDURE public.kb_fire(IN p_max integer DEFAULT 420)
    LANGUAGE plpgsql
    AS $$
declare ua text; r record; i int := 0; v_id bigint;
begin
  select value into ua from runner_settings where key = 'sec_ua';
  if ua is null then raise exception 'runner_settings.sec_ua tanımlı değil'; end if;
  for r in
    select * from (
      select 's' tur, cik, sayfa, null::bigint pt, null::date dd,
             case when sayfa = 'ana' then 'https://data.sec.gov/submissions/CIK'||lpad(cik::text,10,'0')||'.json'
                  else 'https://data.sec.gov/submissions/'||sayfa end u
      from kazanc_bulten_sub where durum = 'bekliyor'
      union all
      select 'i', cik, null, permaticker, d0d, url from kazanc_bulten_istek
      where durum = 'bekliyor' and adim in ('index','belge') and url is not null
    ) z order by tur desc limit p_max
  loop
    v_id := net.http_get(r.u, headers := jsonb_build_object('User-Agent', ua), timeout_milliseconds := 60000);
    if r.tur = 's' then
      update kazanc_bulten_sub set req = v_id, at = now(), durum = 'gonderildi' where cik = r.cik and sayfa = r.sayfa;
    else
      update kazanc_bulten_istek set req = v_id, at = now(), durum = 'gonderildi' where permaticker = r.pt and d0d = r.dd;
    end if;
    i := i + 1;
    if i % 8 = 0 then commit; perform pg_sleep(1.1); end if;
  end loop;
  commit;
end $$;


--
-- Name: kb_pead_ekle(date, numeric); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.kb_pead_ekle(p_bas date DEFAULT NULL::date, p_esik numeric DEFAULT 6) RETURNS jsonb
    LANGUAGE plpgsql
    SET search_path TO 'public'
    AS $$
-- ATHunter pead_yenile() kuralının kopyası: US_MICRO evreni, çeyrekte ilk 2.02 8-K, tepki günü t, RVOL = hacim(t) / önceki 20 işlem günü ort. (en az 10 gün) >= p_esik
declare yr int := case when extract(month from current_date) >= 6 then extract(year from current_date)::int else extract(year from current_date)::int - 1 end;
  d_bas date := coalesce(p_bas, current_date - 30); ids bigint[]; n_olay int; n_yeni int; n_bul int; n_tekrar int;
begin
  create temp table _u on commit drop as
  select distinct u.permaticker from us_univ u join sirket_bilgi sb on sb.pazar = 'US' and sb.permaticker = u.permaticker
  where u.year = yr and u.cikis is null and u.tier = 'micro' and sb.code is not null;
  select array_agg(permaticker) into ids from _u;
  if ids is null then raise exception 'kb_pead_ekle: US_MICRO evreni boş'; end if;

  create temp table _px on commit drop as
  select permaticker, date, volume from sh_sep where permaticker = any(ids) and date >= d_bas - 45 and closeadj > 0;
  create index on _px (permaticker, date);
  create temp table _gun on commit drop as select date, row_number() over (order by date) rn from (select distinct date from _px) x;

  create temp table _ev on commit drop as
  select distinct on (k.permaticker, date_trunc('quarter', k.kabul at time zone 'America/New_York'))
    k.permaticker, k.cik, k.acc, (k.kabul at time zone 'America/New_York') kabul_ny
  from kazanc_8k k join _u u on u.permaticker = k.permaticker
  where (k.kabul at time zone 'America/New_York') >= date_trunc('quarter', d_bas::timestamp) and k.maddeler like '%2.02%'
  order by k.permaticker, date_trunc('quarter', k.kabul at time zone 'America/New_York'), k.kabul;

  create temp table _y on commit drop as
  select e.permaticker, e.cik, e.acc, e.kabul_ny, g.date t, p0.volume / nullif(v.v20, 0) rvol
  from _ev e
  join lateral (select date, rn from _gun where date >= case when e.kabul_ny::time >= time '16:00' then e.kabul_ny::date + 1 else e.kabul_ny::date end order by date limit 1) g on true
  join _px p0 on p0.permaticker = e.permaticker and p0.date = g.date
  join lateral (select avg(x.volume) v20, count(*) n from _px x join _gun gx on gx.date = x.date where x.permaticker = e.permaticker and gx.rn between g.rn - 20 and g.rn - 1) v on true
  where v.n >= 10 and g.date >= d_bas;
  select count(*) into n_olay from _y where rvol >= p_esik;

  insert into kazanc_bulten_istek(permaticker, d0d, cik, et, accession, asama, adim, url, durum, deneme)
  select y.permaticker, y.t, y.cik, y.kabul_ny, y.acc, 3, 'index',
         'https://www.sec.gov/Archives/edgar/data/'||y.cik||'/'||replace(y.acc,'-','')||'/'||y.acc||'-index.htm', 'bekliyor', 0
  from _y y where y.rvol >= p_esik
    and not exists (select 1 from kazanc_bulten b where b.accession = y.acc)
  on conflict (permaticker, d0d) do nothing;
  get diagnostics n_yeni = row_count;

  -- yeniden deneme: hatalı istekler olaydan sonraki 6 gün boyunca her gece baştan; sonra 'bulunamadi'
  update kazanc_bulten_istek set durum = 'bekliyor', deneme = 0, req = null, hata = null
  where asama = 3 and durum = 'hata' and current_date - d0d <= 6;
  get diagnostics n_tekrar = row_count;
  with b as (update kazanc_bulten_istek q set adim = 'bitti', durum = 'bulunamadi'
             where q.asama = 3 and q.durum = 'hata' and current_date - q.d0d > 6 returning q.*)
  insert into kazanc_bulten(accession, cik, permaticker, d0d, durum, indirildi)
  select accession, cik, permaticker, d0d, 'bulunamadi', now() from b
  on conflict (accession) do update set durum = 'bulunamadi', indirildi = now() where kazanc_bulten.durum <> 'tamam';
  get diagnostics n_bul = row_count;

  if n_yeni > 0 or n_bul > 0 then
    insert into veri_log(at, kapsam, code, sorun, kanit, islem, gerekce, durum)
    values (now(), 'kazanc_bulten', 'gece', 'PEAD olayları için bülten kuyruğu',
            jsonb_build_object('olay', n_olay, 'kuyruga', n_yeni, 'tekrar', n_tekrar, 'bulunamadi', n_bul, 'bas', d_bas),
            'kazanc_bulten_istek asama 3', 'gece işi', 'tamam');
  end if;
  return jsonb_build_object('olay', n_olay, 'kuyruga', n_yeni, 'tekrar', n_tekrar, 'bulunamadi', n_bul);
end $$;


--
-- Name: kb_sinif(text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.kb_sinif(p_metin text, OUT o_guidance text, OUT o_tur text, OUT o_cumle text) RETURNS record
    LANGUAGE plpgsql STABLE
    AS $_$
declare t text; p int; s text[]; n int; i int; j int; x text; ctx text; v_rank int; v_best int := 0; v_g text; v_c text; v_ci int; v_ctx text; v_tx text; a numeric[]; v_teyit boolean;
  gw text := '(guidance|outlook|forecasts?|financial targets?)\M';
  met_c text := '\m(revenues?|net sales|sales)\M'; met_k text := '\m(ebitda|eps|earnings|net income|net loss|operating income|operating loss|margins?|per (diluted |basic )?share)\M';
begin
  o_guidance := 'yok';
  if p_metin is null then return; end if;
  t := E'\n' || p_metin || E'\n';
  p := (select min(z.pos) from (select position(m[1] in t) pos from regexp_matches(t, E'(\n[^\n]{0,60}(forward[- ]looking (statements?|information)|safe harbor)[^\n]{0,60}\n)', 'gi') m) z where z.pos > 200);
  if p is not null then t := left(t, p); end if;
  s := array(select trim(y) from regexp_split_to_table(t, E'\n|(?<=[.;!?])\\s+(?=[A-Z•(])') with ordinality u(y, k) where trim(y) <> '' order by k);
  n := coalesce(array_length(s,1),0);

  for i in 1..n loop
    x := s[i];
    if x !~* '(guidance|outlook|forecasts?\M|expects?|expected|financial targets?)' or x ~* 'forward[- ]looking' then continue; end if;
    if x ~* '(not (be )?provid(e|ing)|no longer provid|withdr(ew|awn|aw)|suspend(ed|s)?|will not (provide|issue)|does not provide)[^.]{0,40}(guidance|outlook|forecast)' then continue; end if;
    ctx := array_to_string(s[i:least(i+4,n)], ' ');
    v_g := null; v_tx := x;
    v_teyit := x ~* ('\m(reaffirm(s|ed|ing)?|reiterat(e|es|ed|ing)|maintain(s|ed|ing)?|confirm(s|ed|ing)?|unchanged)\M[^.]{0,100}\m' || gw)
            or x ~* (gw || '[^.]{0,80}\m(unchanged|reaffirmed|reiterated|maintained|confirmed)\M')
            or (x ~* '\mcontinu(e|es|ed) to expect' and x ~ '(\$\s?\d|\d\s?%)');
    a := public.kb_aralik(x);
    if coalesce(array_length(a,1),0) = 4 and x ~* '\m(revenues?|net sales|sales|ebitda|eps|earnings|net income|operating income|per (diluted |basic )?share)\M'
       and x ~* '(previous(ly)?|prior)[^.]{0,40}(guidance|outlook|forecast|range|expect)|(guidance|outlook|forecast)[^.]{0,40}(previous(ly)?|prior)|from (its |the )?(previous|prior)' then
      if a[1] >= a[3] and a[2] >= a[4] and (a[1] > a[3] or a[2] > a[4]) then v_g := 'yukseltti';
      elsif a[1] <= a[3] and a[2] <= a[4] and (a[1] < a[3] or a[2] < a[4]) then v_g := 'dusurdu'; end if;
    end if;
    if v_g is null and (x ~* ('(?<!%)(?<!% )(?<! a )(?<! an )\m(rais(e|es|ed|ing)|increas(es|ed|ing)|lift(s|ed|ing)?|boost(s|ed|ing)?|upwards?|upwardly)\M(?!\s+(in|of)\M)[^.]{0,100}\m' || gw)
                        or x ~* (gw || '[^.]{0,60}\m(raised|increased) to'))
       and x !~* 'represent(s|ing|ed)?\s+an?\s[^.]{0,40}increase'
       and x !~* (gw || '[^.]{0,80}(increase|growth) (of|from|over|compared)[^.]{0,40}(prior|last|previous) (fiscal )?year') then
      v_g := 'yukseltti'; v_tx := coalesce(substring(x from '(?i)((rais|increas|lift|boost|upward).*)'), x);
    end if;
    if v_g is null and (x ~* ('\m(lower(s|ed|ing)?|reduc(e|es|ed|ing)|cut(s|ting)?|downward(ly)?)\M[^.]{0,100}\m' || gw) or x ~* ('\mreduction in [^.]{0,60}\m' || gw)) then
      v_g := 'dusurdu'; v_tx := coalesce(substring(x from '(?i)((lower|reduc|cut|downward).*)'), x);
    end if;
    if v_g is null and not v_teyit and (x ~* ('\m(revis(e|es|ed|ing)|updat(e|es|ed|ing))\M[^.]{0,100}\m' || gw) or x ~* (gw || '[^.]{0,40}\m(revised|updated)\M')) then v_g := 'guncelledi'; end if;
    if v_g is null and v_teyit then v_g := 'teyit'; end if;
    if v_g is null and ((x ~* gw and x ~ '(\$\s?\d|\d\s?%|\d\.\d)')
                        or x ~* '\m(expects?|expected)\M[^.]{0,120}(revenue|sales|ebitda|eps|earnings|net income)[^.]{0,80}(\$\s?\d|\d\s?%)'
                        or x ~* '\mprovid(es|ing) (its |the following )?(financial )?(guidance|outlook)'
                        or (char_length(x) <= 120 and x !~ '\.\s*$' and x ~* gw and (ctx ~ '(\$\s?\d|\d\s?%)' or (ctx ~ '\d' and ctx ~* '\m(expects?|anticipates?|estimates?|range|approximately|projects?)\M')))) then v_g := 'var'; end if;
    if v_g is null then continue; end if;
    -- yalnız gider/yatırım kalemi değişen satır yön sayılmaz
    if v_g in ('yukseltti','dusurdu') and x ~* '\m(expenses?|costs?|opex|capex|capital expenditures?|spending)\M'
       and x !~* '\m(revenues?|net sales|sales|ebitda|eps|earnings|net income|operating income|margins?|per (diluted |basic )?share)\M' then v_g := 'guncelledi'; end if;
    if v_g in ('yukseltti','dusurdu') then
      v_tx := regexp_replace(v_tx, '(?i)(,?\s*(while|and|but)\s+)?(reiterat|reaffirm|maintain|confirm).*$', '');
    end if;
    v_rank := case v_g when 'yukseltti' then 5 when 'dusurdu' then 4 when 'guncelledi' then 3 when 'teyit' then 2 else 1 end;
    if v_rank > v_best then v_best := v_rank; o_guidance := v_g; v_c := x; v_ci := i; v_ctx := case when v_tx ~* (met_c||'|'||met_k) then v_tx else ctx end; end if;
  end loop;

  if v_best > 0 then
    o_cumle := left(v_c, 300);
    if o_guidance in ('yukseltti','dusurdu') then
      if v_ctx !~* (met_c||'|'||met_k) then
        for j in v_ci+1..n loop
          if char_length(s[j]) <= 80 and s[j] ~* gw and s[j] !~ '\.\s*$' then v_ctx := array_to_string(s[j:least(j+8,n)], ' '); exit; end if;
        end loop;
      end if;
      o_tur := nullif(concat_ws('+', case when v_ctx ~* met_c then 'ciro' end, case when v_ctx ~* met_k then 'kar' end), '');
    end if;
  end if;
end $_$;


--
-- Name: kb_sinif_yaz(integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.kb_sinif_yaz(p_limit integer DEFAULT 500) RETURNS jsonb
    LANGUAGE plpgsql
    AS $$
declare n int;
begin
  with b as (select b.accession, b.permaticker, b.d0d, b.metin from kazanc_bulten b
             where b.durum = 'tamam' and not exists (select 1 from kazanc_bulten_sinif s where s.accession = b.accession and s.guncelleme >= b.indirildi)
             order by b.d0d desc limit p_limit)
  insert into kazanc_bulten_sinif(accession, permaticker, d0d, guidance, guidance_tur, cumle, kar_eden, guncelleme)
  select b.accession, b.permaticker, b.d0d, c.o_guidance, c.o_tur, c.o_cumle,
         (select f.netinccmn > 0 from sh_fund f where f.permaticker = b.permaticker and f.date < b.d0d order by f.date desc limit 1), now()
  from b, lateral public.kb_sinif(b.metin) c
  on conflict (accession) do update set permaticker = excluded.permaticker, d0d = excluded.d0d, guidance = excluded.guidance, guidance_tur = excluded.guidance_tur,
    cumle = excluded.cumle, kar_eden = excluded.kar_eden, guncelleme = now();
  get diagnostics n = row_count;
  return jsonb_build_object('yazilan', n, 'kalan', (select count(*) from kazanc_bulten b where b.durum = 'tamam' and not exists (select 1 from kazanc_bulten_sinif s where s.accession = b.accession)));
end $$;


--
-- Name: last_closed_day(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.last_closed_day() RETURNS date
    LANGUAGE sql STABLE
    AS $$
  select case when (now() at time zone 'America/New_York')::time >= '18:00' then (now() at time zone 'America/New_York')::date
              else (now() at time zone 'America/New_York')::date - 1 end $$;


--
-- Name: lbl_all_tick(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.lbl_all_tick() RETURNS void
    LANGUAGE plpgsql
    SET statement_timeout TO '0'
    AS $$
declare k text := (select value from runner_settings where key='anthropic_api_key');
 sys text := (select value from runner_settings where key='lbl_system'); r record; j jsonb; t text;
begin
 for r in select l.symbol_id, l.date, l.req, h.status_code, h.content from lbl_all l join net._http_response h on h.id=l.req where l.status is null loop
  if r.status_code=200 then
   j := r.content::jsonb;
   t := (select string_agg(c->>'text','') from jsonb_array_elements(j->'content') c where c->>'type'='text');
   begin
    update lbl_all set status=200, raw=t, usage=j->'usage', out = case when t ~ '\{' then substring(t from '(?s)\{.*\}')::jsonb end
    where symbol_id=r.symbol_id and date=r.date;
   exception when others then
    update lbl_all set status=200, raw=t, usage=j->'usage' where symbol_id=r.symbol_id and date=r.date;
   end;
  elsif (r.status_code in (429,529) or r.status_code>=500 or r.status_code is null) then
   update lbl_all set req=null, tries=tries+1 where symbol_id=r.symbol_id and date=r.date;
  else
   update lbl_all set status=r.status_code, raw=left(r.content,500) where symbol_id=r.symbol_id and date=r.date;
  end if;
  delete from net._http_response where id=r.req;
 end loop;
 update lbl_all l set req = net.http_post(
   url:='https://api.anthropic.com/v1/messages',
   body:=jsonb_build_object('model','claude-sonnet-5-5','max_tokens',2000,'system',sys,
     'messages',jsonb_build_array(jsonb_build_object('role','user','content',l.prompt))),
   headers:=jsonb_build_object('x-api-key',k,'anthropic-version','2023-06-01','content-type','application/json'),
   timeout_milliseconds:=120000)
 where (l.symbol_id,l.date) in (select symbol_id,date from lbl_all where req is null and status is null and tries<5 limit 2);
 if not exists (select 1 from lbl_all where status is null and tries<5) then perform cron.unschedule('lbl-all'); end if;
end $$;


--
-- Name: lbl_tick(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.lbl_tick() RETURNS void
    LANGUAGE plpgsql
    SET statement_timeout TO '0'
    AS $$
declare k text := (select value from runner_settings where key='anthropic_api_key');
 sys text := (select value from runner_settings where key='lbl_system'); r record; j jsonb; t text;
begin
 for r in select l.symbol_id, l.date, l.req, h.status_code, h.content from lbl_in l join net._http_response h on h.id=l.req where l.status is null loop
  if r.status_code=200 then
   j := r.content::jsonb;
   t := (select string_agg(c->>'text','') from jsonb_array_elements(j->'content') c where c->>'type'='text');
   update lbl_in set status=200, raw=t, usage=j->'usage',
     out = case when t ~ '\{' then substring(t from '(?s)\{.*\}')::jsonb end
   where symbol_id=r.symbol_id and date=r.date;
  elsif (r.status_code in (429,529) or r.status_code>=500 or r.status_code is null) then
   update lbl_in set req=null, tries=tries+1 where symbol_id=r.symbol_id and date=r.date;
  else
   update lbl_in set status=r.status_code, raw=left(r.content,500) where symbol_id=r.symbol_id and date=r.date;
  end if;
  delete from net._http_response where id=r.req;
 end loop;
 update lbl_in l set req = net.http_post(
   url:='https://api.anthropic.com/v1/messages',
   body:=jsonb_build_object('model','claude-sonnet-5-5','max_tokens',2000,'system',sys,
     'messages',jsonb_build_array(jsonb_build_object('role','user','content',l.prompt))),
   headers:=jsonb_build_object('x-api-key',k,'anthropic-version','2023-06-01','content-type','application/json'),
   timeout_milliseconds:=90000)
 where (l.symbol_id,l.date) in (select symbol_id,date from lbl_in where req is null and status is null and tries<5 limit 1);
 if not exists (select 1 from lbl_in where status is null and tries<5) then perform cron.unschedule('lbl'); end if;
end $$;


--
-- Name: lev_run(text, date); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.lev_run(p_code text, p_start date) RETURNS TABLE(date date, px numeric, inpos boolean, r_strat numeric, r_bh numeric, trade boolean)
    LANGUAGE plpgsql
    AS $$
declare r record; v_in boolean := false; v_prev numeric; v_pos_next boolean := false; v_r10 numeric; v_r1m numeric; v_tr boolean;
begin
 for r in select p.date, p.adj,
     p.adj / lag(p.adj,10) over (order by p.date) - 1 r10,
     p.adj / (select q.adj from lev_px q where q.code=p_code and q.date <= (p.date - interval '1 month')::date order by q.date desc limit 1) - 1 r1m
   from lev_px p where p.code=p_code order by p.date loop
   if v_prev is not null and r.date >= p_start then
     -- return today with position decided yesterday
     date := r.date; px := r.adj; inpos := v_in; r_bh := r.adj/v_prev-1;
     r_strat := case when v_in then r.adj/v_prev-1 else 0.02/252 end;
     -- decide at today's close
     v_tr := false;
     if not v_in and r.r10 > 0 and r.r1m > 0 then v_in := true; v_tr := true;
     elsif v_in and r.r10 < -0.03 and r.r1m < 0 then v_in := false; v_tr := true; end if;
     if v_tr then r_strat := (1+r_strat)*(1-0.002)-1; end if;
     trade := v_tr;
     return next;
   end if;
   v_prev := r.adj;
 end loop;
end $$;


--
-- Name: lev_run2(text, text, date, boolean, boolean); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.lev_run2(p_code text, p_sig text, p_start date, p_m21 boolean, p_next boolean) RETURNS TABLE(date date, inpos boolean, r_strat numeric, r_bh numeric, trade boolean)
    LANGUAGE plpgsql
    AS $$
declare r record; v_in boolean := false; v_pend boolean := null; v_prev numeric; v_want boolean;
begin
 for r in select p.date, p.adj, s.r10, case when p_m21 then s.r21 else s.rcal end r1m from lev_sig p join lev_sig s on s.code=p_sig and s.date=p.date
   where p.code=p_code order by p.date loop
   if v_prev is not null and r.date >= p_start then
     date := r.date; r_bh := r.adj/v_prev-1; inpos := v_in; trade := false;
     r_strat := case when v_in then r.adj/v_prev-1 else 0.02/252 end;
     if p_next and v_pend is not null then v_in := v_pend; v_pend := null; r_strat := (1+r_strat)*(1-0.002)-1; trade := true; end if;
     v_want := v_in;
     if not v_in and r.r10 > 0 and r.r1m > 0 then v_want := true;
     elsif v_in and r.r10 < -0.03 and r.r1m < 0 then v_want := false; end if;
     if v_want <> v_in and v_pend is null then
       if p_next then v_pend := v_want; else v_in := v_want; r_strat := (1+r_strat)*(1-0.002)-1; trade := true; end if;
     end if;
     return next;
   end if;
   v_prev := r.adj;
 end loop;
end $$;


--
-- Name: lev_tear(text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.lev_tear(p_c text) RETURNS jsonb
    LANGUAGE sql
    AS $$
with m as (select to_char(date,'YYYY-MM') x, exp(sum(ln(1+r_strat))) gs, exp(sum(ln(1+r_bh))) gb, avg(inpos::int) pos from lev_t where c=p_c group by 1),
q as (select x, pos, exp(sum(ln(gs)) over (order by x)) eq, exp(sum(ln(gb)) over (order by x)) beq from m),
d as (select *, eq/max(eq) over (order by x)-1 dd, beq/max(beq) over (order by x)-1 bdd from q)
select jsonb_build_object('x', jsonb_agg(x order by x), 'eq', jsonb_agg(round(eq::numeric,4) order by x), 'beq', jsonb_agg(round(beq::numeric,4) order by x),
 'dd', jsonb_agg(round(dd::numeric,4) order by x), 'bdd', jsonb_agg(round(bdd::numeric,4) order by x), 'pos', jsonb_agg(round(pos::numeric,2) order by x)) from d $$;


--
-- Name: lev_tear2(text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.lev_tear2(p_c text) RETURNS jsonb
    LANGUAGE sql
    AS $$
with m as (select to_char(date,'YYYY-MM') x, exp(sum(ln(1+r_strat))) gs, exp(sum(ln(1+coalesce(r_und,0)))) gb, avg(inpos::int) pos from lev_t where c=p_c group by 1),
q as (select x, pos, exp(sum(ln(gs)) over (order by x)) eq, exp(sum(ln(gb)) over (order by x)) beq from m),
d as (select *, eq/max(eq) over (order by x)-1 dd, beq/max(beq) over (order by x)-1 bdd from q)
select jsonb_build_object('x', jsonb_agg(x order by x), 'eq', jsonb_agg(round(eq::numeric,4) order by x), 'beq', jsonb_agg(round(beq::numeric,4) order by x),
 'dd', jsonb_agg(round(dd::numeric,4) order by x), 'bdd', jsonb_agg(round(bdd::numeric,4) order by x), 'pos', jsonb_agg(round(pos::numeric,2) order by x)) from d $$;


--
-- Name: m1_tear(text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.m1_tear(p_side text) RETURNS jsonb
    LANGUAGE sql
    AS $$
with q as (select rm, exp(sum(ln(1+s)) over (order by rm)) eq, exp(sum(ln(1+b)) over (order by rm)) beq from m1_m where side=p_side),
d as (select *, eq/max(eq) over (order by rm)-1 dd, beq/max(beq) over (order by rm)-1 bdd from q)
select jsonb_build_object('x', jsonb_agg(to_char(rm,'YYYY-MM') order by rm), 'eq', jsonb_agg(round(eq::numeric,4) order by rm), 'beq', jsonb_agg(round(beq::numeric,4) order by rm),
 'dd', jsonb_agg(round(dd::numeric,4) order by rm), 'bdd', jsonb_agg(round(bdd::numeric,4) order by rm)) from d $$;


--
-- Name: mc_avbs_tick(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.mc_avbs_tick() RETURNS void
    LANGUAGE plpgsql
    AS $$
declare r record; k text;
begin
  select value into k from runner_settings where key='av_key';
  select * into r from mc_avbs where req is null order by symbol_id limit 1 for update skip locked;
  if not found then perform cron.unschedule('mc-avbs'); return; end if;
  update mc_avbs set req = net.http_get(format('https://www.alphavantage.co/query?function=BALANCE_SHEET&symbol=%s&apikey=%s', r.code, k), timeout_milliseconds := 60000) where symbol_id=r.symbol_id;
end $$;


--
-- Name: mc_br_all_run(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.mc_br_all_run() RETURNS void
    LANGUAGE plpgsql
    SET statement_timeout TO '0'
    AS $$
begin
  create table if not exists mc_br_all as
  with b as (select u.year, u.tier, u.symbol_id, u.rank_date rd, u.cik, u.close, u.mcap, u.adv,
    (select row(s.d, s.shares)::text from sec_cc_shares s where s.cik=lpad(u.cik::text,10,'0') and s.d<=u.rank_date and s.d>u.rank_date-200 and s.shares>0 order by s.d desc, s.filed desc limit 1) pre,
    (select row(s.d, s.shares)::text from sec_cc_shares s where s.cik=lpad(u.cik::text,10,'0') and s.d>u.rank_date and s.d<u.rank_date+200 and s.shares>0 order by s.d, s.filed limit 1) post
   from universe_ms2 u),
  c as (select b.*, split_part(trim(both '()' from pre),',',1)::date pre_d, split_part(trim(both '()' from pre),',',2)::numeric pre_s,
     split_part(trim(both '()' from post),',',1)::date post_d, split_part(trim(both '()' from post),',',2)::numeric post_s from b)
  select c.*,
   c.pre_s * coalesce((select exp(sum(ln(f.factor))) from corp_splits f where f.symbol_id=c.symbol_id and f.kind='split' and f.factor>0 and f.date>c.pre_d and f.date<=c.rd),1) pre_adj,
   c.post_s / coalesce((select exp(sum(ln(f.factor))) from corp_splits f where f.symbol_id=c.symbol_id and f.kind='split' and f.factor>0 and f.date>c.rd and f.date<=c.post_d),1) post_adj
  from c;
  insert into runner_settings(key,value,updated_at) values ('mc_br_all','bitti',now()) on conflict (key) do update set value='bitti', updated_at=now();
end $$;


--
-- Name: mc_eod_parse(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.mc_eod_parse() RETURNS integer
    LANGUAGE plpgsql
    AS $$
declare n int;
begin
  update mc_eodq q set eod0 = s.e0, eod1 = s.e1 from (
    select q2.symbol_id, q2.year,
      (select (j.value->>'value')::float8 from jsonb_each(h.content::jsonb) j where abs((j.value->>'date')::date - q2.d0) <= 7 order by abs((j.value->>'date')::date - q2.d0) limit 1) e0,
      (select (j.value->>'value')::float8 from jsonb_each(h.content::jsonb) j where q2.d1 is not null and abs((j.value->>'date')::date - q2.d1) <= 7 order by abs((j.value->>'date')::date - q2.d1) limit 1) e1
    from mc_eodq q2 join net._http_response h on h.id=q2.req and h.status_code=200 and h.content like '{"0"%') s
  where q.symbol_id=s.symbol_id and q.year=s.year and q.eod0 is null;
  get diagnostics n=row_count; return n;
end $$;


--
-- Name: mc_eod_tick(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.mc_eod_tick() RETURNS void
    LANGUAGE plpgsql
    AS $$
declare r record; k text;
begin
  select value into k from runner_settings where key='eodhd_api_key';
  for r in select * from mc_eodq where req is null order by symbol_id, year limit 5 for update skip locked loop
    update mc_eodq set req = net.http_get(format('https://eodhd.com/api/historical-market-cap/%s.US?api_token=%s&from=%s&to=%s&fmt=json', r.code, k, r.d0 - 10, coalesce(r.d1, r.d0) + 10), timeout_milliseconds := 60000)
      where symbol_id=r.symbol_id and year=r.year;
  end loop;
  if not exists (select 1 from mc_eodq where req is null) then perform cron.unschedule('mc-eod'); end if;
end $$;


--
-- Name: mc_eod_tick2(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.mc_eod_tick2() RETURNS void
    LANGUAGE plpgsql
    AS $$
declare r record; k text;
begin
  select value into k from runner_settings where key='eodhd_api_key';
  for r in select * from mc_eodq2 where req is null order by symbol_id, year limit 5 for update skip locked loop
    update mc_eodq2 set req = net.http_get(format('https://eodhd.com/api/historical-market-cap/%s.US?api_token=%s&from=%s&to=%s&fmt=json', r.code, k, r.d0 - 10, r.d0 + 10), timeout_milliseconds := 60000) where symbol_id=r.symbol_id and year=r.year;
  end loop;
  if not exists (select 1 from mc_eodq2 where req is null) then perform cron.unschedule('mc-eod2'); end if;
end $$;


--
-- Name: mcp_read_query(text, integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.mcp_read_query(p_sql text, p_limit integer DEFAULT 500) RETURNS jsonb
    LANGUAGE plpgsql
    SET search_path TO 'public'
    AS $_$
-- MCP: salt okunur sorgu. mcp_reader rolüyle çalışır (yalnız tablo okuma; fonksiyon çalıştırma, yazma yok).
declare r jsonb; q text := btrim(p_sql); me text := current_user;
begin
  q := regexp_replace(q, ';\s*$', '');
  if q ~ ';' then raise exception 'Tek sorgu gönderin (noktalı virgül yok).'; end if;
  if q !~* '^\s*(select|with)\s' then raise exception 'Yalnız SELECT / WITH sorguları.'; end if;
  perform set_config('statement_timeout', '20000', true);
  perform set_config('role', 'mcp_reader', true);
  execute format('select coalesce(jsonb_agg(t), ''[]''::jsonb) from (select * from (%s) s limit %s) t', q, least(greatest(p_limit,1),2000)) into r;
  perform set_config('role', me, true);
  return r;
end $_$;


--
-- Name: midsmall_cleanup(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.midsmall_cleanup() RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
begin
  perform set_config('statement_timeout','0',true);
  delete from daily_bars b using symbols s where s.id=b.symbol_id and s.extra->>'aday'='midsmall';
  delete from symbol_range r using symbols s where s.id=r.symbol_id and s.extra->>'aday'='midsmall' and (r.last_date < '2003-09-10' or r.n_bars=0 or r.last_date is null);
  delete from symbols s where s.extra->>'aday'='midsmall' and not exists (select 1 from symbol_range r where r.symbol_id=s.id)
    and not exists (select 1 from monthly_nv m where m.symbol_id=s.id);
  delete from jobs where kind='daily_hist' and (params->>'from')='2003-01-01';
  insert into data_loads(table_name, source, row_count) values ('daily_bars', 'midsmall_cleanup: aday günlük barları silindi (Efe onayı 2026-11-04)', 0);
end $$;


--
-- Name: midsmall_cleanup_once(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.midsmall_cleanup_once() RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
begin
  if exists (select 1 from runner_settings where key='ms_clean_done') then return; end if;
  if not pg_try_advisory_xact_lock(778899) then return; end if;
  perform midsmall_cleanup();
  insert into runner_settings(key, value) values ('ms_clean_done', now()::text);
end $$;


--
-- Name: ms_build(integer, integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.ms_build(y0 integer DEFAULT 2003, y1 integer DEFAULT 2025) RETURNS void
    LANGUAGE plpgsql
    AS $_$
-- Yıllık mid/small listeleri (Efe onayı 2026-11-06, seçenek 1): aday = symbols.extra.aday='midsmall', ms_excl() boş (ADR, varant, unit, SPAC, fon, imtiyazlı dışarıda),
-- yıl sonunda S&P 500 üyesi değil (aynı CIK/ISIN/isimli bir hat S&P üyesiyse de dışarıda: hisse sınıfı, ticker değişikliği kopyası),
-- Aralık ham kapanış >= $5, yıl içinde >= 6 ay nominal hacim. Aynı şirket (CIK, yoksa ISIN) için tek hat: önceki yıl üyesi, sonra en likit.
-- Sıralama 12 ay medyan nominal hacim (piyasa değeri yalnız kontrol için). İlk 1.000 = mid, sonraki 2.000 = small.
-- Her kümeden sektör payları korunarak en likit 500; yapışkan tampon: önceki yıl aynı kümede üye ve küme içi sıra <= 750 ise kalır.
declare y int; d date;
begin
  drop table if exists ms_ok;
  create temp table ms_ok as
    select s.id symbol_id, coalesce(nullif(f.cik,''), nullif(s.extra->>'isin',''), 'id'||s.id) ckey,
           nullif(f.cik,'') cik, nullif(s.extra->>'isin','') isin, lower(s.name) nm
    from symbols s left join fund_snapshot f on f.symbol_id = s.id
    where s.extra->>'aday'='midsmall' and ms_excl(s.id) is null;
  drop table if exists ms_sp;
  create temp table ms_sp as
    select p.date_from, coalesce(p.date_to,'2100-01-01'::date) date_to, nullif(f.cik,'') cik, nullif(s.extra->>'isin','') isin, lower(s.name) nm
    from sp500_periods p join symbols s on s.id = p.symbol_id left join fund_snapshot f on f.symbol_id = p.symbol_id;
  for y in y0..y1 loop
    d := make_date(y,12,31);
    delete from ms_members where year = y;
    with c0 as (
      select m.symbol_id, o.ckey, coalesce(nullif(f.gic_sector,''), nullif(f.sector,''), 'Bilinmiyor') sector,
        (select percentile_cont(0.5) within group (order by n.nv) from monthly_nv n
          where n.symbol_id = m.symbol_id and n.m between make_date(y,1,1) and make_date(y,12,1) and n.nv > 0) nv12,
        (select count(*) from monthly_nv n where n.symbol_id = m.symbol_id and n.m between make_date(y,1,1) and make_date(y,12,1) and n.nv > 0) nm,
        exists (select 1 from ms_members p where p.year = y-1 and p.symbol_id = m.symbol_id) prev
      from monthly_nv m
      join ms_ok o on o.symbol_id = m.symbol_id
      left join fund_snapshot f on f.symbol_id = m.symbol_id
      where m.m = make_date(y,12,1) and m.close >= 5
        and not exists (select 1 from sp500_periods p where p.symbol_id = m.symbol_id and p.date_from <= d and coalesce(p.date_to,'2100-01-01') >= d)
        and not exists (select 1 from ms_sp q where q.date_from <= d and q.date_to >= d and ((o.cik is not null and q.cik = o.cik) or (o.isin is not null and q.isin = o.isin) or (o.nm is not null and q.nm = o.nm)))
    ), c as (
      select * from (select c0.*, row_number() over (partition by ckey order by prev desc, nm desc, nv12 desc nulls last, symbol_id) dk from c0 where nm >= 6) z where dk = 1
    ), r as (
      select c.*, row_number() over (order by nv12 desc, symbol_id) rk from c
    ), k as (
      select r.*, case when rk <= 1000 then 'mid' else 'small' end cl,
             case when rk <= 1000 then rk else rk - 1000 end crk
      from r where rk <= 3000
    ), k2 as (
      select k.*, exists (select 1 from ms_members p where p.year = y-1 and p.symbol_id = k.symbol_id and p.cluster = k.cl) and k.crk <= 750 kept,
             count(*) over (partition by cl) ncl, count(*) over (partition by cl, sector) nsec
      from k
    ), q0 as (
      select cl, sector, nsec, ncl, 500.0 * nsec / ncl raw from (select distinct cl, sector, nsec, ncl from k2) z
    ), q1 as (
      select q0.*, floor(raw)::int fl, row_number() over (partition by cl order by raw - floor(raw) desc, sector) rr,
             500 - sum(floor(raw)::int) over (partition by cl) rem from q0
    ), q as (
      select cl, sector, fl + case when rr <= rem then 1 else 0 end quota from q1
    ), ks as (
      select cl, sector, count(*) filter (where kept) kk from k2 group by cl, sector
    ), nk as (
      select k2.*, row_number() over (partition by k2.cl, k2.sector order by k2.crk) srk,
             greatest(q.quota - coalesce(ks.kk,0), 0) need
      from k2 join q using (cl, sector) left join ks using (cl, sector) where not k2.kept
    ), nk2 as (
      select nk.*, row_number() over (partition by cl order by (srk <= need) desc, crk) pick,
             500 - (select count(*) from k2 x where x.cl = nk.cl and x.kept) fill
      from nk
    )
    insert into ms_members(year, symbol_id, cluster, nv12, sector, kept, crk)
    select y, symbol_id, cl, nv12, sector, true, crk from k2 where kept
    union all
    select y, symbol_id, cl, nv12, sector, false, crk from nk2 where pick <= fill;
  end loop;
end $_$;


--
-- Name: ms_excl(bigint); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.ms_excl(p bigint) RETURNS text
    LANGUAGE sql STABLE
    AS $_$
-- Mid/small dışlama (sabit kural: SPAC, varant, unit, ADR/yabancı dışarıda; ayrıca kapalı uçlu fon, imtiyazlı hisse/borç, right, test sembolü)
-- 2026-11-08: EODHD'de US etiketli yabancı ana borsa hisseleri (Vonovia, Swatch, Polyus...) dışarıda.
--   Kesin yabancı ek (AG, SE, AB, ASA, Oyj, A/S, PCL, KSC...) ya da 6+ harfli ticker: her durumda dışarıda.
--   plc / N.V. / S.A. / "Ordinary Shares": ABD'ye taşınmış şirket olabilir; home_category Domestic ya da US ISIN ise kalır.
--   Kurallardan kaçanlar: ms_manual_excl tablosu.
select case
  when exists (select 1 from ms_manual_excl x where x.code = s.code) then 'elle: '||(select reason from ms_manual_excl x where x.code = s.code)
  when s.name ~* 'test stock' then 'test'
  when f.home_category ilike 'ADR%' then 'ADR'
  when f.home_category in ('CEF','ETD','ETF','FUND') then 'fon'
  when s.code ~ '-(WS|WT|W)' or s.name ~* '\mwarrants?\M|\mwt exp\M' then 'varant'
  when s.code ~ '-(U|UN)$' or s.name ~* '\munits?\M' then 'unit'
  when s.code ~ '-(R|RT)$' or s.name ~* '\mrights?\M' then 'right'
  when s.code ~ '-P' or s.name ~* '(\d+(\.\d+)?\s*%|\mpreferred\M|\mpfd\M|\mfixed[- ]to[- ]floating\M|\mfixed rate\M|\mnotes? due\M|\mdebentures?\M|\mcapital trust\M|\mNT \d)' then 'imtiyazlı/borç'
  when exists (select 1 from sec_sic c where c.cik = nullif(f.cik,'')::bigint and c.sic = 6770) then 'SPAC'
  when f.symbol_id is null and s.name ~* '\macquisition (corp|corporation|co|company|inc|ltd|limited|holdings)\M' then 'SPAC (isim)'
  when regexp_replace(s.code, '(_old\d*|_pre\d+|\d+)$', '') !~ '^[A-Z]{1,5}(-[A-Z]{1,2})?$' then 'yabancı (ticker)'
  when s.name ~* '(\mADRs?\M|\mADS\M|depositary|\(foreign\)|aktiengesellschaft|public joint stock|\masa$|\mag$|\mag [ab]$|\msa esp$|\mse$|\mspa$|\mab$|\moyj( [ab])?$|\ma/s$|\mkscc?$|\mkpsc$|\mpcl$|\msab de cv$|\mtbk$|\mparticip|^koninklijke)' then 'yabancı (isim)'
  when s.name ~* '(ordinary sh|\mplc$|\mn\.?v\.?$|\ms\.?a\.?$)' and coalesce(f.home_category,'') <> 'Domestic' and coalesce(f.isin, s.extra->>'isin', '') not like 'US%' then 'yabancı (isim)'
  when f.symbol_id is null and s.name ~* '(\mfunds?\M|\mmunicipals?\M|\mincome trust\M|\mterm trust\M|\mmuni\M|\metf\M|\mclosed[- ]end\M)' then 'fon (isim)'
end
from symbols s left join fund_snapshot f on f.symbol_id = s.id where s.id = p $_$;


--
-- Name: ms_fix_build(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.ms_fix_build() RETURNS integer
    LANGUAGE plpgsql
    AS $$
declare n int; begin
truncate ms_mcap_fix;
with nr as (select symbol_id, percentile_cont(0.5) within group (order by r) nr from mc_chk where r between 0.8 and 5 group by 1),
sh as (select year, symbol_id, shares, lag(shares) over w ps, lead(shares) over w ns from universe_ms2 window w as (partition by symbol_id order by year)),
f as (select c.*, n.nr,
   (coalesce(abs(ln(sh.shares/sh.ps)),0) < ln(2) and coalesce(abs(ln(sh.shares/sh.ns)),0) < ln(2) and (sh.ps is not null or sh.ns is not null)) stable
  from mc_chk c left join nr n using (symbol_id) join sh using (year, symbol_id) where c.r<0.5 or c.r>20)
insert into ms_mcap_fix
select year, symbol_id,
  case when r<=0.01 then 1
       when r>=20 and nr is not null and abs(log(r/nr)-3*round(log(r/nr)/3))<0.5 and round(log(r/nr)/3)<>0 and stable then 1
       else coalesce(nr,1.3)/r end,
  case when r<=0.01 then 'float fazla (birim), bizimki tutuldu'
       when r>=20 and nr is not null and abs(log(r/nr)-3*round(log(r/nr)/3))<0.5 and round(log(r/nr)/3)<>0 and stable then 'float eksik (birim), bizimki tutuldu'
       else 'float oranına çekildi' end, r, nr
from f;
get diagnostics n=row_count; return n; end $$;


--
-- Name: ms_ghost_exit(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.ms_ghost_exit() RETURNS integer
    LANGUAGE plpgsql
    SET statement_timeout TO '0'
    AS $$
-- 2026-11-14 (Efe onayı): en az 10 ardışık gün hacim 0 ve kapanış değişmemişse (işlem görmeyen "hayalet" barlar), hisse o dizinin ilk günü evrenden çıkmış sayılır.
declare n int;
begin
  with b as (
    select u.year, u.symbol_id, b.date, (coalesce(b.volume,0)=0 and b.close = lag(b.close) over w) flat
    from universe_ms2 u join daily_bars b on b.symbol_id=u.symbol_id and b.date>u.rank_date and b.date<=least(u.rank_date+400, coalesce(u.cikis,'9999-12-31'))
    window w as (partition by u.year, u.symbol_id order by b.date)),
  r as (select *, sum(case when flat then 0 else 1 end) over (partition by year, symbol_id order by date) grp from b),
  runs as (select year, symbol_id, min(date) d0 from r where flat group by year, symbol_id, grp having count(*) >= 10),
  firstrun as (select year, symbol_id, min(d0) d0 from runs group by 1,2)
  update universe_ms2 u set cikis = f.d0 from firstrun f where f.year=u.year and f.symbol_id=u.symbol_id and (u.cikis is null or f.d0 < u.cikis);
  get diagnostics n = row_count; return n;
end $$;


--
-- Name: ms_mret_build(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.ms_mret_build() RETURNS void
    LANGUAGE plpgsql
    SET statement_timeout TO '0'
    AS $$
begin
  drop table if exists ms_mret;
  create table ms_mret as
  with u as (select year, tier, symbol_id, make_date(year,7,1) d0, least(make_date(year+1,6,30), coalesce(cikis, '2999-12-31')) d1 from universe_ms2),
  me as (select u.year, u.tier, u.symbol_id, date_trunc('month', b.date)::date m,
            (array_agg(b.close*coalesce(b.adj_factor,1) order by b.date desc))[1] p, max(b.date) last_d
         from u join daily_bars b on b.symbol_id=u.symbol_id and b.date between u.d0 - 40 and u.d1
         group by 1,2,3,4)
  select year, tier, symbol_id, m, p, last_d, p/nullif(lag(p) over (partition by year, symbol_id order by m),0) - 1 r from me;
end $$;


--
-- Name: ms_mret_once(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.ms_mret_once() RETURNS void
    LANGUAGE plpgsql
    AS $$
begin
  if exists (select 1 from runner_settings where key='ms_mret_done' and value='1') then return; end if;
  perform ms_mret_build();
  insert into runner_settings(key,value,updated_at) values ('ms_mret_done','1',now()) on conflict (key) do update set value='1', updated_at=now();
end $$;


--
-- Name: ms_pipe_tick(text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.ms_pipe_tick(p_prev text) RETURNS text
    LANGUAGE plpgsql
    SET statement_timeout TO '0'
    AS $_$
declare st text;
begin
  if exists (select 1 from rank_q where not done) then perform rank_tick(); return 'rank'; end if;
  select value into st from runner_settings where key='ms_pipe_state';
  if coalesce(st,'') <> 'cikis_done' then
    execute format('update universe_ms2 u set cikis=p.cikis from %I p where p.year=u.year and p.symbol_id=u.symbol_id', p_prev);
    execute format($q$update universe_ms2 u set cikis=(select min(b.date) from daily_bars b where b.symbol_id=u.symbol_id and b.date>u.rank_date and b.date<=u.rank_date+400
       and b.close*coalesce((select exp(sum(ln(s.factor))) from corp_splits s where s.symbol_id=u.symbol_id and s.kind='split' and not s.in_price and s.factor>0 and s.date>b.date),1) < 0.10)
      where not exists (select 1 from %I p where p.year=u.year and p.symbol_id=u.symbol_id)$q$, p_prev);
    perform ms_ghost_exit(); perform ms_splice_exit();
    insert into runner_settings(key,value,updated_at) values ('ms_pipe_state','cikis_done',now()) on conflict (key) do update set value='cikis_done', updated_at=now();
    update runner_settings set value='0' where key='ms_mret_done';
    return 'cikis';
  end if;
  if exists (select 1 from runner_settings where key='ms_mret_done' and value='0') then perform ms_mret_once(); return 'mret'; end if;
  perform cron.unschedule('ms-pipe');
  update runner_settings set value='bitti' where key='ms_pipe_state';
  return 'bitti';
end $_$;


--
-- Name: ms_post_tick(integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.ms_post_tick(p_n integer DEFAULT 15) RETURNS integer
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
-- Mid/small post_load kuyruğu (2026-11-07): her çağrıda p_n hisse; hata olursa kaydedip devam eder
declare r record; k int := 0;
begin
  for r in select symbol_id from ms_post_queue where done_at is null and err is null order by symbol_id limit p_n for update skip locked loop
    begin
      perform post_load(r.symbol_id);
      update ms_post_queue set done_at = now() where symbol_id = r.symbol_id;
    exception when others then
      update ms_post_queue set err = left(sqlerrm, 300) where symbol_id = r.symbol_id;
    end;
    k := k + 1;
  end loop;
  if k = 0 then perform cron.unschedule('ms-post'); end if;
  return k;
end $$;


--
-- Name: ms_quality_build(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.ms_quality_build() RETURNS void
    LANGUAGE plpgsql
    AS $$
begin
  perform set_config('statement_timeout','0',true);
  drop table if exists ms_quality;
  create table ms_quality as
  select m.year, m.symbol_id, m.cluster, y.yy,
    count(b.date) days, count(b.date) filter (where b.volume>0) voldays, count(b.date) filter (where b.high=b.low) flat,
    percentile_cont(0.5) within group (order by b.close*b.volume) med_nv
  from ms_members m cross join lateral (values (m.year-1),(m.year),(m.year+1)) y(yy)
  left join daily_bars b on b.symbol_id=m.symbol_id and b.date >= make_date(y.yy,1,1) and b.date < make_date(y.yy+1,1,1)
  group by 1,2,3,4;
end $$;


--
-- Name: ms_review_build(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.ms_review_build() RETURNS void
    LANGUAGE plpgsql
    SET statement_timeout TO '0'
    AS $$
begin
 create temp table _mr on commit drop as select year, symbol_id, exp(sum(ln(greatest(1+r,1e-6))))-1 yr, max(abs(r)) mx_m from ms_mret where r is not null group by 1,2;
 create temp table _sp on commit drop as select v.year, v.symbol_id, count(*) spk from rv_spk2 v group by 1,2;
 insert into ms_review
 with base as (
  select u.tier, u.symbol_id, u.year, u.rank_date, coalesce(u.cikis, (select min(n.rank_date) from universe_ms2 n where n.year=u.year+1), u.rank_date+365) end_d, u.mcap, u.adv,
   m.yr, m.mx_m, sp.spk,
   exists (select 1 from ms_mcap_set s where s.year=u.year and s.symbol_id=u.symbol_id and s.aktif) mfix,
   exists (select 1 from ms_splice_jumps j where j.symbol_id=u.symbol_id and j.date>u.rank_date and j.date<=u.rank_date+400) splice
  from universe_ms2 u left join _mr m on m.year=u.year and m.symbol_id=u.symbol_id left join _sp sp on sp.year=u.year and sp.symbol_id=u.symbol_id),
 s as (select *, case
   when splice then 'iflas sonrası seri eklentisi, çıkış yapıldı'
   when mx_m > 2 then 'bir ayda %'||round((mx_m*100)::numeric)||' hareket'
   when yr > 3 then 'yıllık getiri +%'||round((yr*100)::numeric)
   when yr < -0.9 then 'yıllık getiri %'||round((yr*100)::numeric)
   when mfix then 'piyasa değeri düzeltildi (SEC/EODHD)'
   when spk > 0 then 'fiyatsız hacim sıçraması ('||spk||' gün)' end sus from base),
 r as (select *, row_number() over (partition by tier, (sus is not null) order by md5(symbol_id::text||year||'r1')) rn,
   row_number() over (partition by tier order by mcap desc) rb from s)
 select tier, symbol_id, year, rank_date, end_d, mcap, adv, yr, case when rb<=2 and sus is null then 'katmanın en büyük piyasa değeri' else sus end
 from r where (sus is not null and rn<=6) or (sus is null and rn<=12) or rb<=2
 on conflict do nothing;
 insert into runner_settings(key,value,updated_at) values ('ms_review','bitti',now()) on conflict (key) do update set value='bitti', updated_at=now();
end $$;


--
-- Name: ms_review_events(text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.ms_review_events(p_tier text) RETURNS TABLE(symbol_id bigint, code text, start date, end_d date, year integer, mcap numeric, adv numeric, yr_ret double precision, suspect text, exited boolean)
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
  select r.symbol_id, y.code, r.start_d, r.end_d, r.year, r.mcap, r.adv, r.yr_ret, r.suspect, u.cikis is not null
  from ms_review r join symbols y on y.id=r.symbol_id left join universe_ms2 u on u.year=r.year and u.symbol_id=r.symbol_id
  where r.tier = p_tier order by r.suspect nulls last, r.year
$$;


--
-- Name: ms_splice_exit(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.ms_splice_exit() RETURNS integer
    LANGUAGE plpgsql
    SET statement_timeout TO '0'
    AS $$
-- 2026-11-14: split kaydı olmadan (±10 gün) düzeltilmiş kapanış bir günde 10 katın üstüne çıkarsa (iflas sonrası eski hisse iptal, yeni hisse aynı seride) hisse önceki işlem günü evrenden çıkar. Sıçramalar ms_splice_jumps'ta (ms_splice_jumps_fill).
declare n int;
begin
  with f as (select u.year, u.symbol_id, min(j.prev_d) d from universe_ms2 u join ms_splice_jumps j on j.symbol_id=u.symbol_id and j.date>u.rank_date and j.date<=u.rank_date+400 group by 1,2)
  update universe_ms2 u set cikis = f.d from f where f.year=u.year and f.symbol_id=u.symbol_id and (u.cikis is null or f.d < u.cikis);
  get diagnostics n=row_count; return n;
end $$;


--
-- Name: ms_splice_jumps_fill(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.ms_splice_jumps_fill() RETURNS void
    LANGUAGE plpgsql
    SET statement_timeout TO '0'
    AS $$
begin
  insert into ms_splice_jumps
  select symbol_id, date, prev_d, jr from (
    select b.symbol_id, b.date, lag(b.date) over w prev_d, b.adj_close / nullif(lag(b.adj_close) over w,0) jr
    from daily_bars b where b.symbol_id in (select distinct symbol_id from universe_ms2_pre_mc2) and b.date >= '2012-01-01'
    window w as (partition by b.symbol_id order by b.date)) x
  where jr > 10 and not exists (select 1 from corp_splits s where s.symbol_id=x.symbol_id and abs(s.date-x.date)<=10)
  on conflict do nothing;
  insert into runner_settings(key,value,updated_at) values ('splice_fill','bitti',now()) on conflict (key) do update set value='bitti', updated_at=now();
end $$;


--
-- Name: ms_trim_window(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.ms_trim_window() RETURNS bigint
    LANGUAGE plpgsql
    AS $_$
-- Mid/small-only hisselerde fiyat yalnız liste penceresinde tutulur (Efe onayı 2026-11-08):
-- [ilk liste yılı - 1, 1 Ocak] .. [son liste yılı + 1, 31 Aralık]. İlk yılın bir önceki yılı (geriye bakış) verisi zayıfsa
-- (ms_quality: hacimli gün <%95, düz bar >%5 ya da medyan nominal < 250 bin $) pencere liste yılından başlar.
-- S&P 500 üyeliği olan hisselere dokunulmaz. Olay öncesi seriler (_pre) devam sembolünün penceresini kullanır.
-- Silinen barlar daily_bars_deleted'a yedeklenir.
declare n bigint;
begin
  perform set_config('statement_timeout','0',true);
  create temp table if not exists _w as
    select m.symbol_id,
      make_date(min(m.year) - case when coalesce((select q.days>0 and q.voldays::float/q.days>=0.95 and q.flat::float/q.days<=0.05 and q.med_nv>=250000
          from ms_quality q where q.symbol_id=m.symbol_id and q.year=(select min(year) from ms_members x where x.symbol_id=m.symbol_id) and q.yy=q.year-1), true) then 1 else 0 end, 1, 1) a,
      make_date(max(m.year)+1,12,31) b
    from ms_members m where not exists (select 1 from sp500_periods p where p.symbol_id=m.symbol_id) group by 1;
  insert into _w select s.id, w.a, w.b from symbols s join symbols d on d.exchange=s.exchange and d.code=s.extra->'spin_off'->>'devam' join _w w on w.symbol_id=d.id
    where s.extra ? 'spin_off' and not exists (select 1 from sp500_periods p where p.symbol_id=s.id);
  with d as (delete from daily_bars b using _w w where b.symbol_id=w.symbol_id and (b.date < w.a or b.date > w.b)
    returning b.symbol_id,b.date,b.open,b.high,b.low,b.close,b.adj_close,b.volume,b.split_factor,b.adj_factor,b.vol_factor)
  insert into daily_bars_deleted select d.*, now(), 'mid/small liste penceresi dışı' from d;
  get diagnostics n = row_count;
  drop table _w;
  return n;
end $_$;


--
-- Name: n_analyze(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.n_analyze() RETURNS void
    LANGUAGE plpgsql
    AS $$
begin
  drop table if exists n_all;
  create table n_all as
  select p.symbol_id, p.tn, extract(year from p.d)::int yr, p.r0,
    case when p.gap5=5 then sign(p.r0)*p.p5 end s5, case when p.gap20=20 then sign(p.r0)*p.p20 end s20,
    e.typ, (e.symbol_id is null and not exists (select 1 from n_anyev a where a.symbol_id=p.symbol_id and a.tn0 between p.tn-3 and p.tn+3)) ctl
  from n_px p left join n_ev e on e.symbol_id=p.symbol_id and e.tn0=p.tn
  where p.gap0=1 and p.c_prev>=5 and abs(exp(p.r0)-1)<=1 and p.d>='2019-01-01' and p.r0 is not null;
  delete from n_all where typ is null and not ctl;
  alter table n_all add column dec int;
  update n_all a set dec=z.dec from (select symbol_id, tn, ntile(10) over(partition by yr order by abs(r0)) dec from n_all) z where z.symbol_id=a.symbol_id and z.tn=a.tn;
  drop table if exists n_cm;
  create table n_cm as select yr, dec, avg(s5) c5, avg(s20) c20, count(*) n from n_all where ctl group by 1,2;
  drop table if exists n_evd;
  create table n_evd as select a.symbol_id, a.tn, a.yr, a.typ, a.r0, a.s5, a.s20, a.s5-c.c5 d5, a.s20-c.c20 d20,
    case when a.typ like 'analist%' then case when a.tn >= (select tn from n_tday where d>='2025-01-01' order by d limit 1) then 'kontrol' when a.tn >= (select tn from n_tday where d>='2022-04-01' order by d limit 1) then 'ana' end
         else case when a.yr>=2024 then 'kontrol' else 'ana' end end per
  from n_all a join n_cm c using(yr,dec) where a.typ is not null;
end $$;


--
-- Name: n_build_px(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.n_build_px() RETURNS void
    LANGUAGE plpgsql
    AS $$
begin
  drop table if exists n_px;
  create table n_px as
  with sp as (select t.tn, t.d, ln(b.close) ls from n_tday t join daily_bars b on b.symbol_id=50659 and b.date=t.d),
  x as (select b.symbol_id, sp.tn, sp.d, b.close c, ln(b.adj_close) la, sp.ls from daily_bars b join (select distinct symbol_id from n_sym) m using(symbol_id) join sp on sp.d=b.date where b.adj_close>0 and b.close>0)
  select symbol_id, tn, d, c, la, ls,
    lag(c) over w c_prev,
    (la - lag(la) over w) - (ls - lag(ls) over w) r0,
    (lead(la,5) over w - la) - (lead(ls,5) over w - ls) p5,
    (lead(la,20) over w - la) - (lead(ls,20) over w - ls) p20,
    lead(tn,20) over w - tn gap20, lead(tn,5) over w - tn gap5, tn - lag(tn) over w gap0
  from x window w as (partition by symbol_id order by tn);
  create index on n_px(symbol_id, tn);
end $$;


--
-- Name: news19_events(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.news19_events() RETURNS jsonb
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
-- Katalog AR_HABER19: 2019 haberli sert günler (S&P 500). Çıktı: [id, symbol_id, code, tarih, günün getirisi, z, grup, tür, piyasa günü, 1 ay ATR, 3 ay ATR, +21 gün tarihi, +63 gün tarihi, başlık]
-- 1 ay / 3 ay = (21 / 63 işlem günü sonraki kapanış − haber günü kapanışı) / ATR14 (bir önceki gün). Artı = fiyat yükseldi.
select coalesce(jsonb_agg(jsonb_build_array(e.id, e.symbol_id, e.code, e.date, round(e.r::numeric,4), round(e.z::numeric,2),
  case when e.market_day then 'Piyasa günü' else e.ntype_final end, e.ntype_final, e.market_day,
  round(((t.c21-t.c0)/nullif(t.atr,0))::numeric,2), round(((t.c63-t.c0)/nullif(t.atr,0))::numeric,2),
  (select b.date from daily_bars b where b.symbol_id=e.symbol_id and b.date>e.date order by b.date offset 20 limit 1),
  (select b.date from daily_bars b where b.symbol_id=e.symbol_id and b.date>e.date order by b.date offset 62 limit 1),
  e.items->0->>'title') order by e.date, e.code), '[]'::jsonb)
from news_events e join t89 t on t.id=e.id
where e.ntype_final is not null and e.date between '2019-01-01' and '2019-12-31'
$$;


--
-- Name: news19_items(bigint); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.news19_items(p_id bigint) RETURNS jsonb
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
-- Katalog AR_HABER19: seçili olayın haber başlıkları (en fazla 8). [başlık, kaynak, link, tarih]
select coalesce(jsonb_agg(jsonb_build_array(x->>'title', x->>'source_name', x->>'news_url', x->>'date')), '[]'::jsonb)
from (select x from news_events e, jsonb_array_elements(e.items) with ordinality a(x,i) where e.id=p_id order by i limit 8) s
$$;


--
-- Name: news19_series(bigint); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.news19_series(p_symbol bigint) RETURNS jsonb
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
-- Katalog AR_HABER19 grafiği: 2019 başından son haberin 3 ay sonrasına kadar düzeltilmiş günlük fiyat + 50 günlük basit ortalama.
-- Çıktı: [tarih, açılış, yüksek, düşük, kapanış, MA50]
with lim as (select greatest('2019-12-31'::date, coalesce((select max(x.d) from news_events e cross join lateral (select b.date d from daily_bars b where b.symbol_id=e.symbol_id and b.date>e.date order by b.date offset 62 limit 1) x where e.symbol_id=p_symbol and e.ntype_final is not null and e.date<='2019-12-31'),'2019-12-31')) d),
b as (select date, open*adj_factor o, high*adj_factor h, low*adj_factor l, close*adj_factor c,
  avg(close*adj_factor) over (order by date rows 49 preceding) ma, count(*) over (order by date rows 49 preceding) n
  from daily_bars where symbol_id=p_symbol and close>0 and adj_factor>0 and date between '2018-09-01' and (select d from lim))
select coalesce(jsonb_agg(jsonb_build_array(date, round(o::numeric,4), round(h::numeric,4), round(l::numeric,4), round(c::numeric,4), case when n=50 then round(ma::numeric,4) end) order by date), '[]'::jsonb)
from b where date>='2019-01-01'
$$;


--
-- Name: news_classify(text, boolean); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.news_classify(t text, earn boolean) RETURNS text
    LANGUAGE sql IMMUTABLE
    AS $$
-- Haber türü (anahtar kelime, öncelik sırasıyla). t = günün başlıkları (küçük harf, birleşik). earn = bilanço tarihi (eps_hist) gün-1..gün.
-- 2026-11-09 (Efe): "ürün/onay/sözleşme" üçe bölündü: ilaç/klinik, sözleşme/ortaklık, yeni ürün/talep. Fiyatlama elle etiketlenir.
select case
  when t ~ '(acqui|merger|buyout|takeover|tender offer|to buy [a-z]|bid for|bids for|agrees to sell|to be bought|being bought|deal to buy|all-stock deal|go private|approach to|sale of|exploring (a )?sale|strategic alternatives|spin.?off|divest)' then 'satın alma/satış'
  when t ~ '(13d|activist|starboard|elliott|icahn|board shake|proxy fight)' then 'aktivist'
  when earn or t ~ '(earnings|results|q[1-4] |quarter|eps|revenue beat|revenue miss|profit|sales (rise|fall|beat|miss))' then 'bilanço'
  when t ~ '(guidance|outlook|forecast|preannounc|warns|cuts .*view|raises .*view|lowers .*view)' then 'beklenti'
  when t ~ '(upgrade|downgrade|price target|initiat|turns bearish|turns bullish|bullish call|bearish call|outperform|underperform|overweight|underweight|cut to (sell|neutral|hold)|raised to (buy|outperform|overweight)|to (buy|sell|neutral) at )' then 'analist'
  when t ~ '(fda|approval|approved|clinical|trial data|phase [1234]|study)' then 'ilaç/klinik'
  when t ~ '(contract|wins order|orders for|partnership|partners with|carriage|deal with|agreement with)' then 'sözleşme/ortaklık'
  when t ~ '(launch|unveil|new product|patent|subscribers)' then 'yeni ürün/talep'
  when t ~ '(lawsuit|probe|investigation|subpoena| sec |doj|antitrust|fine[ds]? |court|verdict|recall|regulator|ban |wildfire|bankrupt|hack|breach)' then 'hukuk/regülasyon'
  when t ~ '(ceo (steps|resign|depart|to leave|out)|names new ceo|new ceo|chief executive|cfo (steps|resign))' then 'yönetim'
  when t ~ '(tariff|trade war|china trade|fed |interest rate|oil|saudi|shutdown|sector|stocks (rally|slump|surge|fall|tumble|sell off|plunge|jump|soar|drop)|chip stocks|semiconductor|software stocks|tech stocks|bank stocks)' then 'sektör/makro'
  else 'diğer' end $$;


--
-- Name: news_ev_tick(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.news_ev_tick() RETURNS void
    LANGUAGE plpgsql
    SET statement_timeout TO '0'
    AS $$
declare snk text := (select value from runner_settings where key='stocknews_api_key');
 ek text := (select value from runner_settings where key='eodhd_api_key'); n int;
begin
 update news_ev v set sn_status=r.status_code, sn_body=case when r.status_code=200 and r.content ~ '^\s*\{' then r.content::jsonb end
  from net._http_response r where r.id=v.sn_req and v.sn_status is null;
 update news_ev v set eod_status=r.status_code, eod_body=case when r.status_code=200 and r.content ~ '^\s*\[' then r.content::jsonb end
  from net._http_response r where r.id=v.eod_req and v.eod_status is null;
 update news_ev set sn_req=null, sn_status=null, tries=tries+1 where (sn_status=429 or sn_status>=500) and tries<5;
 update news_ev set eod_req=null, eod_status=null, tries=tries+1 where (eod_status=429 or eod_status>=500) and tries<5;
 update news_ev v set sn_req = net.http_get('https://stocknewsapi.com/api/v1?tickers='||v.tk||'&date='||to_char(v.date-3,'MMDDYYYY')||'-'||to_char(v.date,'MMDDYYYY')||'&items=50&page=1&token='||snk)
  where (v.symbol_id,v.date) in (select symbol_id,date from news_ev where sn_req is null order by date limit 2);
 update news_ev v set eod_req = net.http_get('https://eodhd.com/api/news?s='||v.tk||'.US&from='||to_char(v.date-3,'YYYY-MM-DD')||'&to='||to_char(v.date,'YYYY-MM-DD')||'&limit=50&fmt=json&api_token='||ek)
  where (v.symbol_id,v.date) in (select symbol_id,date from news_ev where eod_req is null order by date limit 2);
 get diagnostics n = row_count;
 insert into runner_settings(key,value) values ('eodhd_calls:'||to_char(now() at time zone 'utc','YYYY-MM-DD'), (n*5)::text)
  on conflict (key) do update set value=(runner_settings.value::int + n*5)::text;
 if not exists (select 1 from news_ev where sn_status is null or eod_status is null) then
  update runner_settings set value='1' where key='news_ev_done';
  perform cron.unschedule('news-ev');
 end if;
end $$;


--
-- Name: news_events_tick(integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.news_events_tick(p_n integer DEFAULT 4) RETURNS integer
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
-- news_events kuyruğu: yanıtı gelenleri ayrıştırır, 503/hata alanları yeniden kuyruğa koyar, p_n yeni istek gönderir (Stock News API hız sınırı).
declare k text; r record; c int := 0;
begin
  update news_events e set status = h.status_code,
    items = case when h.status_code=200 then coalesce((h.content::jsonb)->'data','[]'::jsonb) end
  from net._http_response h where h.id=e.rid and e.status is null;
  update news_events set rid=null, status=null, sent_at=null where status is not null and status<>200;
  select trim(both '"' from value::text) into k from runner_settings where key='stocknews_api_key';
  for r in select id, code, date from news_events where rid is null order by id limit p_n loop
    update news_events set sent_at=now(), rid=net.http_get('https://stocknewsapi.com/api/v1?tickers='||r.code||'&items=10&date='||to_char(r.date-1,'MMDDYYYY')||'-'||to_char(r.date,'MMDDYYYY')||'&token='||k) where id=r.id;
    c := c+1;
  end loop;
  return c;
end $$;


--
-- Name: nm_norm(text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.nm_norm(t text) RETURNS text
    LANGUAGE sql IMMUTABLE
    AS $$
 select trim(regexp_replace(regexp_replace(regexp_replace(lower(coalesce(t,'')), '[^a-z0-9 ]', ' ', 'g'),
   '\m(the|inc|incorporated|corp|corporation|co|company|ltd|limited|plc|llc|lp|l p|sa|nv|ag|class [a-z]|common stock|ordinary shares|new|de|holdings?|group)\M', ' ', 'g'), '\s+', ' ', 'g')) $$;


--
-- Name: nw_diff(text, integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.nw_diff(p_sql text, p_lag integer) RETURNS TABLE(n_d bigint, n bigint, diff double precision, t double precision)
    LANGUAGE plpgsql
    AS $_$
-- p_sql: select i (sıra), d (bool), y; döner: d grubu − diğerleri ortalama farkı ve Newey-West t
begin
  return query execute format($q$
  with x as (%s), m as (select avg(y) filter (where d) m1, avg(y) filter (where not d) m0, avg(d::int) p, count(*) nn, count(*) filter (where d) n1 from x where y is not null),
  u as (select x.i, case when x.d then (x.y-m.m1)/m.p else -(x.y-m.m0)/(1-m.p) end u from x, m where x.y is not null),
  g as (select gs.l, sum(a.u*b.u) s from generate_series(0,%s) gs(l) cross join u a join u b on b.i = a.i - gs.l group by gs.l)
  select m.n1, m.nn, m.m1-m.m0, (m.m1-m.m0)/ (sqrt((select sum(case when g.l=0 then g.s else 2*(1-g.l::float8/(%s+1))*g.s end) from g))/m.nn) from m$q$, p_sql, p_lag, p_lag);
end $_$;


--
-- Name: nw_mean(text, integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.nw_mean(p_sql text, p_lag integer) RETURNS TABLE(n bigint, m double precision, t double precision)
    LANGUAGE plpgsql
    AS $_$
-- p_sql: select i (sıra), y; ortalama ve Newey-West t
begin return query execute format($q$
 with x as (%s), mm as (select avg(y) m, count(*) nn from x where y is not null), u as (select i, y - mm.m u from x, mm where y is not null),
 g as (select gs.l, sum(a.u*b.u) s from generate_series(0,%s) gs(l) cross join u a join u b on b.i = a.i - gs.l group by gs.l)
 select mm.nn, mm.m, mm.m / (sqrt((select sum(case when g.l=0 then g.s else 2*(1-g.l::float8/(%s+1))*g.s end) from g))/mm.nn) from mm$q$, p_sql, p_lag, p_lag); end $_$;


--
-- Name: ol_collect(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.ol_collect() RETURNS jsonb
    LANGUAGE plpgsql
    AS $$
declare r record; o record; v_ok int := 0; v_tek int := 0; v_h int := 0; v_son date;
begin
  select max(date) into v_son from public.sh_sep where date > current_date - 10;  -- son işlem günü
  for r in select i.*, h.status_code st, h.content c, h.error_msg em from public.opsiyon_leaps_istek i
           join net._http_response h on h.id=i.req and h.created >= i.at - interval '2 minutes' where i.durum='gonderildi' loop
    if r.st is distinct from 200 then
      update public.opsiyon_leaps_istek set durum=case when r.deneme>=3 then 'hata' else 'bekliyor' end, hata=coalesce(r.st::text,'')||' '||left(coalesce(r.em,r.c,''),120) where permaticker=r.permaticker; v_h := v_h+1; continue;
    end if;
    select * into o from public.ol_ozet(r.c);
    if o.durum='tamam' then
      insert into public.opsiyon_leaps(permaticker,ticker,tier,opsiyon_var,en_uzak_vade,vade_sayisi,leaps_vade_sayisi,leaps_acik_pozisyon,veri_tarihi,kaynak_mesaj,alindi,durum)
      values(r.permaticker,r.ticker,r.tier,case when o.opsiyon_var then true end,o.en_uzak_vade,nullif(o.vade_sayisi,0),case when o.opsiyon_var then o.leaps_vade_sayisi end,case when o.opsiyon_var then o.leaps_acik_pozisyon end,o.veri_tarihi,o.mesaj,now(),
        case when not o.opsiyon_var then 'kaynakta_veri_yok' when o.veri_tarihi < v_son then 'eski_veri' when o.leaps_vade_sayisi > 0 then 'leaps_var' else 'leaps_yok' end)
      on conflict (permaticker) do update set ticker=excluded.ticker,tier=excluded.tier,opsiyon_var=excluded.opsiyon_var,en_uzak_vade=excluded.en_uzak_vade,vade_sayisi=excluded.vade_sayisi,leaps_vade_sayisi=excluded.leaps_vade_sayisi,leaps_acik_pozisyon=excluded.leaps_acik_pozisyon,veri_tarihi=excluded.veri_tarihi,kaynak_mesaj=excluded.kaynak_mesaj,alindi=now(),durum=excluded.durum;
      update public.opsiyon_leaps_istek set durum='bitti', hata=null where permaticker=r.permaticker; v_ok := v_ok+1;
    else
      update public.opsiyon_leaps_istek set durum=case when r.deneme>=3 or o.durum='hata' then 'hata' else 'bekliyor' end, hata=o.mesaj where permaticker=r.permaticker; v_tek := v_tek+1;
    end if;
  end loop;
  return jsonb_build_object('bitti',v_ok,'tekrar_hata',v_tek,'http_hata',v_h,'kalan',(select count(*) from public.opsiyon_leaps_istek where durum in ('bekliyor','gonderildi')));
end $$;


--
-- Name: ol_fire(integer); Type: PROCEDURE; Schema: public; Owner: -
--

CREATE PROCEDURE public.ol_fire(IN p_n integer DEFAULT 80)
    LANGUAGE plpgsql
    AS $$
declare r record; v_key text; v_id bigint;
begin
  select value into v_key from public.runner_settings where key='av_key';
  for r in select permaticker, ticker from public.opsiyon_leaps_istek where durum='bekliyor' order by permaticker limit p_n loop
    v_id := net.http_get('https://www.alphavantage.co/query?function=HISTORICAL_OPTIONS&symbol='||replace(r.ticker,'.','-')||'&apikey='||v_key, timeout_milliseconds := 60000);
    update public.opsiyon_leaps_istek set req=v_id, at=now(), durum='gonderildi', deneme=deneme+1 where permaticker=r.permaticker;
    commit;
    perform pg_sleep(1.05);
  end loop;
end $$;


--
-- Name: ol_ozet(text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.ol_ozet(p_content text) RETURNS TABLE(durum text, opsiyon_var boolean, en_uzak_vade date, vade_sayisi integer, leaps_vade_sayisi integer, leaps_acik_pozisyon bigint, veri_tarihi date, mesaj text)
    LANGUAGE plpgsql IMMUTABLE
    AS $$
declare j jsonb; v_d date;
begin
  begin j := p_content::jsonb; exception when others then return query select 'hata', null::boolean, null::date, null::int, null::int, null::bigint, null::date, left(p_content,150); return; end;
  if j ? 'Information' or j ? 'Note' or j ? 'Error Message' then
    return query select 'tekrar', null::boolean, null::date, null::int, null::int, null::bigint, null::date, left(coalesce(j->>'Information', j->>'Note', j->>'Error Message'),150); return;
  end if;
  if jsonb_typeof(j->'data') = 'array' and jsonb_array_length(j->'data') > 0 then
    select max((e->>'date')::date) into v_d from jsonb_array_elements(j->'data') e;
    return query
    select 'tamam', true, max((e->>'expiration')::date), count(distinct e->>'expiration')::int,
           (count(distinct e->>'expiration') filter (where (e->>'expiration')::date > v_d + interval '12 months'))::int,
           coalesce(sum(nullif(e->>'open_interest','')::numeric) filter (where (e->>'expiration')::date > v_d + interval '12 months'),0)::bigint,
           v_d, left(j->>'message',150)
    from jsonb_array_elements(j->'data') e;
  elsif j ? 'message' then
    return query select 'tamam', false, null::date, 0, 0, 0::bigint, null::date, left(j->>'message',150);
  else
    return query select 'hata', null::boolean, null::date, null::int, null::int, null::bigint, null::date, left(p_content,150);
  end if;
end $$;


--
-- Name: orb_build(text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.orb_build(p_tier text) RETURNS void
    LANGUAGE plpgsql
    SET statement_timeout TO '0'
    AS $$
declare r record; n int; rh float8; rl float8; k int; e int; j int; x int; xo boolean; d text; kd text; h int; lim int;
begin
 delete from orb_tr where tier=p_tier;
 for r in
  select c.id, c.d0, e.symbol_id, u.cikis, b.ds, b.o, b.h, b.l, b.c
  from pead_c c join pead_ev e on e.id=c.id join universe_ms2 u on u.year=e.year and u.symbol_id=e.symbol_id
  cross join lateral (select array_agg(date order by date) ds, array_agg(open*adj_close/close order by date) o, array_agg(high*adj_close/close order by date) h,
     array_agg(low*adj_close/close order by date) l, array_agg(adj_close order by date) c
     from (select * from daily_bars x where x.symbol_id=e.symbol_id and x.date>=c.d0 and x.date<=c.d0+150 and x.close>0 and x.adj_close>0 order by date limit 80) z) b
  where c.tier=p_tier and c.d0>='2013-07-01' and not exists (select 1 from ms_exclude_y m where m.year=e.year and m.symbol_id=e.symbol_id)
 loop
  n := coalesce(array_length(r.ds,1),0);
  if n < 5 or r.ds[1] <> r.d0 then continue; end if;
  -- evrenden çıkış sınırı
  lim := n; if r.cikis is not null then lim := coalesce((select max(i) from generate_subscripts(r.ds,1) i where r.ds[i]<=r.cikis), 0); end if;
  if lim < 5 then continue; end if;
  rh := greatest(r.h[1],r.h[2],r.h[3]); rl := least(r.l[1],r.l[2],r.l[3]);
  foreach d in array array['L','S'] loop
   foreach kd in array array['f','u'] loop
    e := null;
    if kd='u' then e := 4;
    else
     for k in 4..least(13, lim-1) loop
      if (d='L' and r.c[k] > rh) or (d='S' and r.c[k] < rl) then e := k+1; exit; end if;
     end loop;
    end if;
    if e is null or e > lim then continue; end if;
    foreach h in array array[20,60] loop
     x := least(e+h, lim); xo := false;
     for j in e..least(e+h-1, lim-1) loop
      if (d='L' and r.c[j] < rl) or (d='S' and r.c[j] > rh) then x := j+1; xo := true; exit; end if;
     end loop;
     insert into orb_tr values (p_tier, r.id, r.symbol_id, d, kd, h, r.ds[e], r.ds[x], xo);
    end loop;
   end loop;
  end loop;
 end loop;
 insert into runner_settings(key,value,updated_at) values('orb_build_'||p_tier,now()::text,now()) on conflict (key) do update set value=excluded.value, updated_at=now();
end $$;


--
-- Name: orb_fmt(text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.orb_fmt(p_k text) RETURNS text
    LANGUAGE sql
    AS $$
 select string_agg(p||': %'||replace(yillik::text,'.',',')||' ('||replace(round(sharpe,2)::text,'.',',')||')', ', ' order by p) from orb_metrics(split_part(p_k,'_',1)||'_') where k=p_k $$;


--
-- Name: orb_metrics(text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.orb_metrics(p_prefix text) RETURNS TABLE(p text, k text, yillik numeric, sharpe numeric, maxdd numeric, yatirim numeric)
    LANGUAGE sql
    AS $$
with a as (select k, d, eq, inv from orb_eq where k like p_prefix||'%' union all select k,d,eq,inv from t150_all where k in ('IWM','SPY')),
r as (select k, d, eq, inv, eq/lag(eq) over (partition by k order by d)-1 r, case when d<'2020-01-01' then 'ana' else 'kontrol' end p from a),
dd as (select *, eq/max(eq) over (partition by k,p order by d)-1 ddv from r)
select p, k, round(((exp(sum(ln(greatest(1+r,1e-9))) filter (where r is not null)) ^ (252.0/count(r)))-1)::numeric*100,1),
 round((avg(r)/nullif(stddev(r),0)*sqrt(252))::numeric,3), round(min(ddv)::numeric*100,1), round(avg(inv)::numeric*100)
from dd group by 1,2 order by 1,2 $$;


--
-- Name: orb_sim(text, text, text, integer, double precision); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.orb_sim(p_tier text, p_dir text, p_kind text, p_hold integer, p_cost double precision) RETURNS void
    LANGUAGE plpgsql
    SET statement_timeout TO '0'
    AS $$
declare d date; cash float8 := 1; eqv float8; c record; sz float8; n int; b record; hc float8 := p_cost/2; key text := p_tier||'_'||p_dir||'_'||p_kind||'_'||p_hold||'_'||p_cost; sg int := case when p_dir='L' then 1 else -1 end;
begin
 drop table if exists opos; create temp table opos(tid bigint, symbol_id bigint, exit_date date, exit_open boolean, psz float8, pin float8, px float8) on commit drop;
 truncate opos;
 delete from orb_eq where k=key;
 for d in select date from daily_bars where symbol_id=69834 and date between '2013-07-01' and '2026-11-14' order by date loop
   -- açılışta çıkanlar
   update opos p set px = x.open*x.adj_close/x.close from daily_bars x where p.exit_open and p.exit_date=d and x.symbol_id=p.symbol_id and x.date=d and x.close>0;
   select coalesce(sum(greatest(0, psz*(1 + sg*(px/pin-1)))),0) into eqv from opos where exit_open and exit_date<=d;
   cash := cash + eqv*(1-hc); delete from opos where exit_open and exit_date<=d;
   -- girişler (açılış)
   select count(*), coalesce(sum(greatest(0, psz*(1 + sg*(px/pin-1)))),0) into n, eqv from opos;
   eqv := eqv + cash;
   for c in select t.id, t.symbol_id, t.exit_date, t.exit_open from orb_tr t where t.tier=p_tier and t.dir=p_dir and t.kind=p_kind and t.hold=p_hold and t.entry_date=d order by md5(t.id::text) loop
     exit when n>=30;
     sz := least(eqv/30, cash); exit when sz<=1e-9;
     select open, close, adj_close into b from daily_bars where symbol_id=c.symbol_id and date=d;
     continue when b.open is null or b.open<=0 or b.close<=0;
     insert into opos values (c.id, c.symbol_id, c.exit_date, c.exit_open, sz*(1-hc), b.open*b.adj_close/b.close, b.open*b.adj_close/b.close);
     cash := cash - sz; n := n+1;
   end loop;
   -- kapanış fiyatı
   update opos p set px = x.adj_close from daily_bars x where x.symbol_id=p.symbol_id and x.date=d and x.adj_close>0;
   select coalesce(sum(greatest(0, psz*(1 + sg*(px/pin-1)))),0) into eqv from opos where not exit_open and exit_date<=d;
   cash := cash + eqv*(1-hc); delete from opos where not exit_open and exit_date<=d;
   select count(*), coalesce(sum(greatest(0, psz*(1 + sg*(px/pin-1)))),0) into n, eqv from opos;
   insert into orb_eq values (key, d, cash+eqv, eqv/nullif(cash+eqv,0), n);
 end loop;
end $$;


--
-- Name: orb_sim_tier(text, double precision); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.orb_sim_tier(p_tier text, p_cost double precision) RETURNS void
    LANGUAGE plpgsql
    SET statement_timeout TO '0'
    AS $$
declare d text; k text; h int;
begin
 foreach d in array array['L','S'] loop foreach k in array array['f','u'] loop foreach h in array array[60,20] loop
   perform orb_sim(p_tier,d,k,h,p_cost);
 end loop; end loop; end loop;
 insert into runner_settings(key,value,updated_at) values('orb_sim_'||p_tier,now()::text,now()) on conflict (key) do update set value=excluded.value, updated_at=now();
end $$;


--
-- Name: orb_tab(text, text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.orb_tab(p_tier text, p_dir text) RETURNS jsonb
    LANGUAGE sql
    AS $$
 select jsonb_build_object('tables', jsonb_agg(jsonb_build_object('title', case p when 'ana' then 'Tem 2013–2019 (ana dönem)' else '2020–Kas 2026 (kontrol dönemi)' end,
  'cols', jsonb_build_array('Seri','Yıllık getiri (Sharpe)','Max düşüş','Yatırımda'), 'rows', rows) order by p))
 from (select p, jsonb_agg(jsonb_build_array(
   case when k like '%_f_60_%' then 'Strateji, 60 gün' when k like '%_f_20_%' then 'Strateji, 20 gün' when k like '%_u_60_%' then 'Filtresiz, 60 gün' when k like '%_u_20_%' then 'Filtresiz, 20 gün' else k end,
   fpc(yillik)||' ('||fsh(sharpe)||')', fpc(maxdd), '%'||yatirim) order by case when k like '%_f_60%' then 1 when k like '%_f_20%' then 2 when k like '%_u_60%' then 3 when k like '%_u_20%' then 4 when k='IWM' then 5 else 6 end) rows
  from orb_metrics(p_tier||'_') where k like p_tier||'_'||p_dir||'_%' or k in ('IWM','SPY') group by p) z $$;


--
-- Name: orb_tab(text, text, text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.orb_tab(p_tier text, p_dir text, p_cost text) RETURNS jsonb
    LANGUAGE sql
    AS $$
 select jsonb_build_object('tables', jsonb_agg(jsonb_build_object('title', case p when 'ana' then 'Tem 2013–2019 (ana dönem)' else '2020–Kas 2026 (kontrol dönemi)' end,
  'cols', jsonb_build_array('Seri','Yıllık getiri (Sharpe)','Max düşüş','Yatırımda'), 'rows', rows) order by p))
 from (select p, jsonb_agg(jsonb_build_array(
   case when k like '%_f_60_%' then 'Strateji, 60 gün' when k like '%_f_20_%' then 'Strateji, 20 gün' when k like '%_u_60_%' then 'Filtresiz, 60 gün' when k like '%_u_20_%' then 'Filtresiz, 20 gün' else k end,
   '%'||replace(yillik::text,'.',',')||' ('||replace(round(sharpe,2)::text,'.',',')||')', '%'||replace(maxdd::text,'.',','), '%'||yatirim) order by case when k like '%_f_60%' then 1 when k like '%_f_20%' then 2 when k like '%_u_60%' then 3 when k like '%_u_20%' then 4 when k='IWM' then 5 else 6 end) rows
  from orb_metrics(p_tier||'_') where k like p_tier||'_'||p_dir||'_%' or k in ('IWM','SPY') group by p) z $$;


--
-- Name: os_run(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.os_run() RETURNS integer
    LANGUAGE plpgsql
    AS $$
declare r record; v_left int := 0; v_n int := 0;
begin
 drop table if exists os_w; create table os_w (date date primary key, w numeric, r numeric, sig boolean);
 for r in select * from os_d order by date loop
   insert into os_w values (r.date, case when v_left>0 then 1.5 else 1.0 end, r.r, false);
   if v_left>0 then v_left := v_left-1; end if;
   if v_left=0 and r.mult <= -5 then v_left := 21; v_n := v_n+1; update os_w set sig=true where date=r.date; end if;
 end loop;
 return v_n;
end $$;


--
-- Name: pcr_collect(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.pcr_collect() RETURNS jsonb
    LANGUAGE plpgsql
    AS $_$
declare r record; j jsonb; v_ok int := 0; v_tek int := 0; v_bos int := 0;
begin
  for r in select i.*, h.status_code st, h.content c, h.error_msg em from public.pcr_istek i
           join net._http_response h on h.id=i.req and h.created >= i.at - interval '2 minutes' where i.durum='gonderildi' loop
    begin
      if r.st is distinct from 200 then raise exception 'HTTP %', r.st; end if;
      j := r.c::jsonb;
      if j->>'put_call_ratio_full_chain' ~ '^[0-9]+(\.[0-9]+)?$' and j->>'date' = r.tarih::text then
        insert into public.macro_series(series_code,date,value) values('PCR_SPY', r.tarih, (j->>'put_call_ratio_full_chain')::numeric) on conflict (series_code,date) do nothing;
        update public.pcr_istek set durum='bitti', hata=null where tarih=r.tarih; v_ok := v_ok+1;
      elsif j ? 'Information' or j ? 'Note' then
        update public.pcr_istek set durum=case when r.deneme>=5 then 'hata' else 'bekliyor' end, hata=left(coalesce(j->>'Information',j->>'Note'),150) where tarih=r.tarih; v_tek := v_tek+1;
      else
        update public.pcr_istek set durum='bos', hata=left(r.c,150) where tarih=r.tarih; v_bos := v_bos+1;
      end if;
    exception when others then
      update public.pcr_istek set durum=case when r.deneme>=5 then 'hata' else 'bekliyor' end, hata=left(coalesce(r.em,sqlerrm),150) where tarih=r.tarih; v_tek := v_tek+1;
    end;
  end loop;
  return jsonb_build_object('bitti',v_ok,'tekrar',v_tek,'bos',v_bos,'kalan',(select count(*) from public.pcr_istek where durum in ('bekliyor','gonderildi')));
end $_$;


--
-- Name: pcr_fire(integer, numeric); Type: PROCEDURE; Schema: public; Owner: -
--

CREATE PROCEDURE public.pcr_fire(IN p_n integer DEFAULT 90, IN p_bekle numeric DEFAULT 1.05)
    LANGUAGE plpgsql
    AS $$
declare r record; v_key text; v_id bigint;
begin
  select value into v_key from public.runner_settings where key='av_key';
  for r in select tarih from public.pcr_istek where durum='bekliyor' order by hafta_sonu desc, tarih limit p_n loop
    v_id := net.http_get('https://www.alphavantage.co/query?function=HISTORICAL_PUT_CALL_RATIO&symbol=SPY&date='||r.tarih||'&apikey='||v_key, timeout_milliseconds := 60000);
    update public.pcr_istek set req=v_id, at=now(), durum='gonderildi', deneme=deneme+1 where tarih=r.tarih;
    commit;
    perform pg_sleep(p_bekle);
  end loop;
end $$;


--
-- Name: pe_cat_rvol_build(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.pe_cat_rvol_build() RETURNS integer
    LANGUAGE plpgsql
    AS $$
declare n int; begin
insert into catalog_events(setup_id, src_table, src_id, symbol_id, code, exchange, event_time, side, entry, ret_20, ret_60, bench_60, year, size_bucket, extra, ret_pct)
select 36, 'sh_sep', p.permaticker::bigint*100000 + (p.d0d - date '2000-01-01'), null, e.ticker, 'US', (p.d0d::timestamp + time '16:00') at time zone 'America/New_York', 'long', e.pp1,
 (select s.closeadj from sh_sep s where s.permaticker=p.permaticker and s.date>=e.dp1 and s.date<=coalesce(e.dlast,e.dp61) order by s.date offset 20 limit 1)/nullif(e.pp1,0)-1,
 e.pp61/nullif(e.pp1,0)-1, (e.pp61/nullif(e.pp1,0)-1) - p.drift, extract(year from p.d0d)::int, 'Micro',
 jsonb_build_object('_pk', p.permaticker, '_d', p.dec::text, '_p', p.per, 'RVOL dilimi', p.dec, 'RVOL', replace(to_char(p.v,'FM9990.0'),'.',',')||'x',
   'Açıklama tepkisi (micro ortalaması üstü)', pe_p(r.ear), '60 gün (micro ortalaması üstü)', pe_p(p.drift),
   '8-K saati (New York)', coalesce(to_char(e.et,'DD.MM.YYYY HH24:MI'),'yok (hacimle seçildi)')),
 e.pp61/nullif(e.pp1,0)-1
from pe_set p join pe_ev2 e on e.permaticker=p.permaticker and e.ea=p.ea
left join pe_r4 r on r.permaticker=p.permaticker and r.ea=p.ea
where p.sname='rv20' and p.tier='micro';
get diagnostics n=row_count;
insert into runner_settings(key,value) values ('pe_cat_rvol', n::text) on conflict (key) do update set value=excluded.value;
return n; end $$;


--
-- Name: pe_cat_rvol_build2(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.pe_cat_rvol_build2() RETURNS integer
    LANGUAGE plpgsql
    SET statement_timeout TO '0'
    AS $$
declare n int; begin
 delete from catalog_events where setup_id=36;
 insert into catalog_events(setup_id, src_table, src_id, symbol_id, code, exchange, event_time, side, entry, ret_20, ret_60, bench_60, year, size_bucket, extra, ret_pct)
 select 36, 'sh_sep', r.permaticker::bigint*100000 + (r.d0d - date '2000-01-01'), null, e.ticker, 'US', (r.d0d::timestamp + time '16:00') at time zone 'America/New_York', 'long', e.pp1,
  (select s.closeadj from sh_sep s where s.permaticker=r.permaticker and s.date>=e.dp1 and s.date<=coalesce(e.dlast,e.dp61) order by s.date offset 20 limit 1)/nullif(e.pp1,0)-1,
  e.pp61/nullif(e.pp1,0)-1, (e.pp61/nullif(e.pp1,0)-1) - r.drift, extract(year from r.d0d)::int, 'Micro',
  jsonb_build_object('_pk', r.permaticker, '_y', case when r.ear>0 then 'poz' else 'neg' end, '_d', r.rdec::text, '_p', r.per, '_g', r.gap, '_t', r.ear, '_rv', r.rv20,
   'Tepki', pe_p(r.ear*100), 'Gap', pe_p(r.gap*100), 'RVOL', replace(to_char(r.rv20,'FM9990.0'),'.',',')||'x', 'RVOL dilimi', r.rdec,
   '60 gün (micro ortalaması üstü)', pe_p(r.drift*100), '8-K saati (New York)', coalesce(to_char(e.et,'DD.MM.YYYY HH24:MI'),'yok (hacimle seçildi)')),
  e.pp61/nullif(e.pp1,0)-1
 from (select distinct on (x.permaticker, x.d0d) x.* from (select r.*, ntile(10) over (partition by r.qtr, (r.ear>0) order by r.rv20) rdec from pe_r4 r where r.tier='micro' and r.rv20>=0 and r.ear is not null) x order by x.permaticker, x.d0d, x.ea) r
 join pe_ev2 e on e.permaticker=r.permaticker and e.ea=r.ea and e.tier=r.tier
 where e.pp1 > 0;
 get diagnostics n=row_count;
 perform catalog_refresh_cache();
 insert into runner_settings(key,value) values ('pe_cat_rvol2', n::text||' '||now()) on conflict (key) do update set value=excluded.value;
 return n; end $$;


--
-- Name: pe_ct2_build(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.pe_ct2_build() RETURNS integer
    LANGUAGE plpgsql
    SET statement_timeout TO '0'
    AS $$
begin
 -- Takvim zamanlı portföy, günlük yeniden dengeleme YOK: her olay girişte eşit tutar, sonra kendi fiyatıyla büyür (buy & hold ağırlık).
 create table if not exists pe_ctd2 as
 select h.tier, h.dec, s.date, sum(s.dv)/sum(s.vp) r, count(*) n
 from (select e.permaticker, e.tier, e.dec, (select date from pe_td where i=e.t0+1) d1, e.dp61 from pe_r4 e where e.dec in (1,10)) h
 cross join lateral (select x.date, (x.closeadj - lag(x.closeadj) over w)/first_value(x.closeadj) over w dv, lag(x.closeadj) over w / first_value(x.closeadj) over w vp
   from sh_sep x where x.permaticker=h.permaticker and x.date between h.d1 and h.dp61 window w as (order by x.date)) s
 where s.dv is not null group by 1,2,3;
 -- Aylık yeniden dengelenen grup endeksi (benchmark): her ay başı eşit ağırlık, ay içinde buy & hold
 create table if not exists pe_mb as
 with m as (select tier, permaticker, date_trunc('month',date)::date mo, exp(sum(ln(1+r)))-1 mr from pe_dr group by 1,2,3)
 select tier, mo, avg(mr) r, count(*) n from m group by 1,2;
 insert into runner_settings(key,value) values ('pe_ct2_done', now()::text) on conflict (key) do update set value=excluded.value;
 return 1;
end $$;


--
-- Name: pe_ct3_build(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.pe_ct3_build() RETURNS integer
    LANGUAGE plpgsql
    SET statement_timeout TO '0'
    AS $$
begin
 -- Tüm bilançolar portföyü (aynı yöntem): her olay t0+1 kapanışında eşit tutarla girer, 60 gün buy & hold
 create table if not exists pe_ctd_all as
 select h.tier, s.date, sum(s.dv)/sum(s.vp) r, count(*) n
 from (select e.permaticker, e.tier, (select date from pe_td where i=e.t0+1) d1, e.dp61 from pe_r4 e) h
 cross join lateral (select x.date, (x.closeadj - lag(x.closeadj) over w)/first_value(x.closeadj) over w dv, lag(x.closeadj) over w / first_value(x.closeadj) over w vp
   from sh_sep x where x.permaticker=h.permaticker and x.date between h.d1 and h.dp61 window w as (order by x.date)) s
 where s.dv is not null group by 1,2;
 insert into runner_settings(key,value) values ('pe_ct3_done', now()::text) on conflict (key) do update set value=excluded.value;
 return 1;
end $$;


--
-- Name: pe_ct_build(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.pe_ct_build() RETURNS integer
    LANGUAGE plpgsql
    SET statement_timeout TO '0'
    AS $$
begin
 create table if not exists pe_ctd as
 select h.tier, h.dec, s.date, avg(s.r) r, count(*) n
 from (select e.permaticker, e.tier, e.dec, (select date from pe_td where i=e.t0+1) d1, e.dp61 from pe_r4 e where e.dec in (1,10)) h
 cross join lateral (select date, closeadj/lag(closeadj) over (order by date) - 1 r from sh_sep x where x.permaticker=h.permaticker and x.date between h.d1 and h.dp61) s
 where s.r is not null group by 1,2,3;
 insert into runner_settings(key,value) values ('pe_ct_done', now()::text) on conflict (key) do update set value=excluded.value;
 return 1;
end $$;


--
-- Name: pe_ctx_build(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.pe_ctx_build() RETURNS integer
    LANGUAGE plpgsql
    SET statement_timeout TO '0'
    AS $$
begin
 -- Uç değerlerden arındırılmış portföy: 60 günlük grup üstü getirisi her grubun en üst ve en alt %1'inde olan olaylar çıkarılır (dw<>drift).
 create table if not exists pe_ctd2x as
 select h.tier, h.dec, s.date, sum(s.dv)/sum(s.vp) r, count(*) n
 from (select e.permaticker, e.tier, e.dec, (select date from pe_td where i=e.t0+1) d1, e.dp61 from pe_r4 e where e.dec in (1,10) and e.dw = e.drift) h
 cross join lateral (select x.date, (x.closeadj - lag(x.closeadj) over w)/first_value(x.closeadj) over w dv, lag(x.closeadj) over w / first_value(x.closeadj) over w vp
   from sh_sep x where x.permaticker=h.permaticker and x.date between h.d1 and h.dp61 window w as (order by x.date)) s
 where s.dv is not null group by 1,2,3;
 insert into runner_settings(key,value) values ('pe_ctx_done', now()::text) on conflict (key) do update set value=excluded.value;
 return 1;
end $$;


--
-- Name: pe_dr_build(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.pe_dr_build() RETURNS integer
    LANGUAGE plpgsql
    SET statement_timeout TO '0'
    AS $$
declare y int;
begin
 for y in 2004..2026 loop
  insert into pe_dr
  select s.permaticker, s.date, s.r, u.tier from (
    select x.permaticker, x.date, x.closeadj/lag(x.closeadj) over (partition by x.permaticker order by x.date)-1 r
    from sh_sep x where x.permaticker in (select permaticker from us_univ where year in (y-1,y) and tier<>'sp500')
      and x.date between make_date(y,1,1)-10 and make_date(y,12,31)) s
  join us_univ u on u.permaticker=s.permaticker and u.tier<>'sp500'
   and u.year = case when extract(month from s.date)>=6 then extract(year from s.date)::int else extract(year from s.date)::int-1 end
  where s.date between make_date(y,1,1) and make_date(y,12,31) and s.r is not null
    and (u.cikis is null or s.date <= u.cikis)
  on conflict do nothing;
  insert into runner_settings(key,value) values ('pe_dr_year', y::text) on conflict (key) do update set value=excluded.value;
 end loop;
 insert into pe_idx select tier, date, avg(r), count(*) from pe_dr group by 1,2 on conflict do nothing;
 insert into runner_settings(key,value) values ('pe_dr_done', now()::text) on conflict (key) do update set value=excluded.value;
 return 1;
end $$;


--
-- Name: pe_ev2_build(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.pe_ev2_build() RETURNS integer
    LANGUAGE plpgsql
    SET statement_timeout TO '0'
    AS $$
begin
 -- 0. gün (20 Kasım düzeltmesi): SEC 8-K kabul saati (UTC) New York saatine çevrilir; 16:00 ve sonrası -> ertesi gün; işlem günü değilse sonraki ilk işlem günü.
 -- Kabul saati yoksa yedek: 8-K tarihinden sonraki ilk işlem günü ve ertesi gün arasından adet hacmi yüksek olan.
 create table if not exists pe_t0 as
 with e as (
   select distinct on (q.permaticker, q.ea, u.tier) q.permaticker, q.ticker, q.calendardate, q.ea, u.tier, t.cik
   from pe_q q join us_univ u on u.permaticker=q.permaticker and u.tier<>'sp500'
     and u.year = case when extract(month from q.ea)>=6 then extract(year from q.ea)::int else extract(year from q.ea)::int-1 end
   left join sh_tickers2 t on t.permaticker=q.permaticker
   where q.ea between '2004-09-01' and '2026-07-31' and (u.cikis is null or q.ea <= u.cikis)
   order by q.permaticker, q.ea, u.tier, q.calendardate),
 a as (select e.*, (select min(k.accept_raw::timestamptz) from pe_8k k where k.cik=e.cik and k.filing_date=e.ea) acc from e),
 b as (select a.*, (a.acc at time zone 'America/New_York') et from a),
 c as (select b.*, case when b.et is null then null when b.et::time >= '16:00' then b.et::date+1 else b.et::date end d0 from b),
 d as (select c.*, (select min(i) from pe_td where date >= coalesce(c.d0, c.ea)) ta from c)
 select d.*,
   case when d.d0 is not null then d.ta
        else (select case when coalesce(v1.volume,0) >= coalesce(v0.volume,0) and v1.volume is not null then d.ta+1 else d.ta end
              from pe_td x0 join pe_td x1 on x1.i=x0.i+1
              left join sh_sep v0 on v0.permaticker=d.permaticker and v0.date=x0.date
              left join sh_sep v1 on v1.permaticker=d.permaticker and v1.date=x1.date
              where x0.i=d.ta) end t0,
   case when d.d0 is not null then 'sec_saat' else 'hacim' end t0_kaynak
 from d where d.ta is not null;
 create table if not exists pe_ev2 as
 with p as (select t.*, (select date from pe_td where i=t.t0-2) dm2, (select date from pe_td where i=t.t0-1) dm1, (select date from pe_td where i=t.t0) d0d,
   (select date from pe_td where i=t.t0+1) dp1, (select date from pe_td where i=t.t0+61) dp61 from pe_t0 t where t.t0 is not null)
 select p.*,
  (select closeadj from sh_sep s where s.permaticker=p.permaticker and s.date<=p.dm2 order by date desc limit 1) pm2,
  (select close from sh_sep s where s.permaticker=p.permaticker and s.date<=p.dm1 order by date desc limit 1) c_1,
  (select open from sh_sep s where s.permaticker=p.permaticker and s.date=p.d0d) o0,
  (select volume from sh_sep s where s.permaticker=p.permaticker and s.date=p.d0d) v0,
  (select closeadj from sh_sep s where s.permaticker=p.permaticker and s.date<=p.dp1 order by date desc limit 1) pp1,
  (select s.closeadj from sh_sep s where s.permaticker=p.permaticker and s.date<=p.dp61 order by date desc limit 1) pp61,
  (select max(s.date) from sh_sep s where s.permaticker=p.permaticker and s.date<=p.dp61) dlast,
  (select avg(s.volume) from sh_sep s where s.permaticker=p.permaticker and s.date between (select date from pe_td where i=p.t0-20) and p.dm1) v20,
  (select avg(s.volume*s.close) from sh_sep s where s.permaticker=p.permaticker and s.date between (select date from pe_td where i=p.t0-20) and p.dm1) dv20
 from p where p.dp61 is not null;
 insert into runner_settings(key,value) values ('pe_ev2_done', now()::text) on conflict (key) do update set value=excluded.value;
 return 1;
end $$;


--
-- Name: pe_ev3_build(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.pe_ev3_build() RETURNS integer
    LANGUAGE plpgsql
    SET statement_timeout TO '0'
    AS $_$
declare r record; lastp bigint := -1; lastd date;
begin
 if exists (select 1 from pg_tables where tablename='pe_ann3') then return 0; end if;
 create table if not exists pe_cal as select d::date date, (select min(i) from pe_td where pe_td.date >= d::date) ta from generate_series('2004-01-01'::date, '2026-12-31'::date, '1 day') d;
 create unique index if not exists pe_cal_d on pe_cal(date);
 create table if not exists pe_u as select distinct permaticker from us_univ where tier in ('micro','small','mid');
 -- 1) SEC 8-K / 8-K/A (2.02)
 create table if not exists pe_a_sec as
 select t.permaticker, (k.accept_raw::timestamptz at time zone 'America/New_York') et, k.form, 'sec'::text src
 from pe_8k2 k join sh_tickers2 t on t.cik=k.cik join pe_u u on u.permaticker=t.permaticker
 where k.filing_date between '2004-06-01' and '2026-08-31';
 alter table pe_a_sec add column if not exists d0 date;
 update pe_a_sec set d0 = case when et::time >= '16:00' then et::date+1 else et::date end;
 create index if not exists pe_a_sec_pd on pe_a_sec(permaticker, d0);
 -- 2) Sharadar kod 22, SEC'te ±3 gün karşılığı yoksa
 create table if not exists pe_a_sha as
 select a.permaticker, a.date::timestamp et, null::text form, 'sharadar'::text src, a.date d0
 from sh_ea a join pe_u u on u.permaticker=a.permaticker
 where a.codes ~ '(^|\|)22(\||$)' and a.date between '2004-06-01' and '2026-08-31'
   and not exists (select 1 from pe_a_sec s where s.permaticker=a.permaticker and s.d0 between a.date-3 and a.date+4);
 create table if not exists pe_ann2 as
 with c as (select permaticker, et, form, src, d0 from pe_a_sec union all select permaticker, et, form, src, d0 from pe_a_sha),
 d as (select c.*, cal.ta from c join pe_cal cal on cal.date=c.d0)
 select d.*, case when d.src='sec' then d.ta else
   (select case when coalesce(v1.volume,0) > coalesce(v0.volume,0) then d.ta+1 else d.ta end
    from pe_td x0 join pe_td x1 on x1.i=x0.i+1 left join sh_sep v0 on v0.permaticker=d.permaticker and v0.date=x0.date
    left join sh_sep v1 on v1.permaticker=d.permaticker and v1.date=x1.date where x0.i=d.ta) end t0
 from d where d.ta is not null;
 insert into runner_settings(key,value) values ('pe_ev3_step', 'ann2 '||now()) on conflict (key) do update set value=excluded.value;
 -- 3) Çeyrek kuralı (Efe, 20 Kasım): ilk açıklama olay; sonraki 60 gün içindekiler (asıl bilanço, 8-K/A) sayılmaz
 create table pe_ann3 (permaticker bigint, t0 int, et timestamp, form text, src text, n_merged int default 1, primary key (permaticker, t0));
 for r in select a.permaticker, a.t0, min(a.et) et, min(a.form) form, min(a.src) src, (select date from pe_td where i=a.t0) d from pe_ann2 a where a.t0 is not null group by a.permaticker, a.t0 order by a.permaticker, a.t0 loop
   if r.permaticker <> lastp or r.d > lastd + 60 then
     insert into pe_ann3(permaticker, t0, et, form, src) values (r.permaticker, r.t0, r.et, r.form, r.src);
     lastp := r.permaticker; lastd := r.d;
   else
     update pe_ann3 set n_merged = n_merged + 1 where permaticker=lastp and t0=(select max(t0) from pe_ann3 where permaticker=lastp);
   end if;
 end loop;
 insert into runner_settings(key,value) values ('pe_ev3_step', 'ann3 '||now()) on conflict (key) do update set value=excluded.value;
 return 1;
end $_$;


--
-- Name: pe_ev3_prices(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.pe_ev3_prices() RETURNS integer
    LANGUAGE plpgsql
    SET statement_timeout TO '0'
    AS $$
begin
 create table if not exists pe_ev3 as
 with a as (select a.*, (select date from pe_td where i=a.t0) d0d from pe_ann3 a where a.t0 is not null),
 b as (select a.*, u.tier from a join us_univ u on u.permaticker=a.permaticker and u.tier in ('micro','small','mid')
   and u.year = case when extract(month from a.d0d)>=6 then extract(year from a.d0d)::int else extract(year from a.d0d)::int-1 end
   and (u.cikis is null or a.d0d <= u.cikis)
   where a.d0d between '2004-09-01' and '2026-07-31'),
 p as (select b.*, (select date from pe_td where i=b.t0-2) dm2, (select date from pe_td where i=b.t0-1) dm1,
   (select date from pe_td where i=b.t0+1) dp1, (select date from pe_td where i=b.t0+61) dp61 from b)
 select p.*,
  (select ticker from sh_tickers2 t where t.permaticker=p.permaticker) ticker,
  (select closeadj from sh_sep s where s.permaticker=p.permaticker and s.date<=p.dm2 order by date desc limit 1) pm2,
  (select close from sh_sep s where s.permaticker=p.permaticker and s.date<=p.dm1 order by date desc limit 1) c_1,
  (select open from sh_sep s where s.permaticker=p.permaticker and s.date=p.d0d) o0,
  (select volume from sh_sep s where s.permaticker=p.permaticker and s.date=p.d0d) v0,
  (select closeadj from sh_sep s where s.permaticker=p.permaticker and s.date<=p.dp1 order by date desc limit 1) pp1,
  (select s.closeadj from sh_sep s where s.permaticker=p.permaticker and s.date<=p.dp61 order by date desc limit 1) pp61,
  (select max(s.date) from sh_sep s where s.permaticker=p.permaticker and s.date<=p.dp61) dlast,
  (select avg(s.volume) from sh_sep s where s.permaticker=p.permaticker and s.date between (select date from pe_td where i=p.t0-20) and p.dm1) v20,
  -- akıl kontrolü: 0. günden önceki 3 günün en yüksek hacmi ve o günün mutlak getirisi
  (select max(s.volume) from sh_sep s where s.permaticker=p.permaticker and s.date between (select date from pe_td where i=p.t0-3) and p.dm1) vpre,
  (select max(s.volume) from sh_sep s where s.permaticker=p.permaticker and s.date between p.dp1 and (select date from pe_td where i=p.t0+3)) vpost
 from p where p.dp61 is not null;
 insert into runner_settings(key,value) values ('pe_ev3_step', 'ev3 '||now()) on conflict (key) do update set value=excluded.value;
 return 1;
end $$;


--
-- Name: pe_ev3_prices_b(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.pe_ev3_prices_b() RETURNS integer
    LANGUAGE plpgsql
    SET statement_timeout TO '0'
    AS $$
begin
 create table if not exists pe_ev3x as
 with a as (select a.*, (select date from pe_td where i=a.t0) d0d from pe_ann3b a where not exists (select 1 from pe_ann3 o where o.permaticker=a.permaticker and o.t0=a.t0)),
 b as (select a.*, u.tier from a join us_univ u on u.permaticker=a.permaticker and u.tier in ('micro','small','mid')
   and u.year = case when extract(month from a.d0d)>=6 then extract(year from a.d0d)::int else extract(year from a.d0d)::int-1 end
   and (u.cikis is null or a.d0d <= u.cikis)
   where a.d0d between '2004-09-01' and '2026-07-31'),
 p as (select b.*, (select date from pe_td where i=b.t0-2) dm2, (select date from pe_td where i=b.t0-1) dm1,
   (select date from pe_td where i=b.t0+1) dp1, (select date from pe_td where i=b.t0+61) dp61 from b)
 select p.*,
  (select ticker from sh_tickers2 t where t.permaticker=p.permaticker) ticker,
  (select closeadj from sh_sep s where s.permaticker=p.permaticker and s.date<=p.dm2 order by date desc limit 1) pm2,
  (select close from sh_sep s where s.permaticker=p.permaticker and s.date<=p.dm1 order by date desc limit 1) c_1,
  (select open from sh_sep s where s.permaticker=p.permaticker and s.date=p.d0d) o0,
  (select volume from sh_sep s where s.permaticker=p.permaticker and s.date=p.d0d) v0,
  (select closeadj from sh_sep s where s.permaticker=p.permaticker and s.date<=p.dp1 order by date desc limit 1) pp1,
  (select s.closeadj from sh_sep s where s.permaticker=p.permaticker and s.date<=p.dp61 order by date desc limit 1) pp61,
  (select max(s.date) from sh_sep s where s.permaticker=p.permaticker and s.date<=p.dp61) dlast,
  (select avg(s.volume) from sh_sep s where s.permaticker=p.permaticker and s.date between (select date from pe_td where i=p.t0-20) and p.dm1) v20,
  -- akıl kontrolü: 0. günden önceki 3 günün en yüksek hacmi ve o günün mutlak getirisi
  (select max(s.volume) from sh_sep s where s.permaticker=p.permaticker and s.date between (select date from pe_td where i=p.t0-3) and p.dm1) vpre,
  (select max(s.volume) from sh_sep s where s.permaticker=p.permaticker and s.date between p.dp1 and (select date from pe_td where i=p.t0+3)) vpost
 from p where p.dp61 is not null;
 insert into runner_settings(key,value) values ('pe_ev3_step', 'ev3x '||now()) on conflict (key) do update set value=excluded.value;
 return 1;
end $$;


--
-- Name: pe_ev_build(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.pe_ev_build() RETURNS integer
    LANGUAGE plpgsql
    SET statement_timeout TO '0'
    AS $$
begin
 drop table if exists pe_td; drop table if exists pe_ci; drop table if exists pe_ev;
 create table pe_td as select date, (row_number() over (order by date))::int i from (select distinct date from pe_idx where tier='mid') z;
 create unique index on pe_td(i); create unique index on pe_td(date);
 create table pe_ci as select x.tier, t.i, t.date, exp(sum(ln(1+x.r)) over (partition by x.tier order by t.i)) ci from pe_idx x join pe_td t using (date);
 create unique index on pe_ci(tier, i);
 create table pe_ev as
 with e as (select q.permaticker, q.ticker, q.calendardate, q.ea, u.tier from pe_q q join us_univ u on u.permaticker=q.permaticker and u.tier<>'sp500'
   and u.year = case when extract(month from q.ea)>=6 then extract(year from q.ea)::int else extract(year from q.ea)::int-1 end
   where q.ea between '2004-09-01' and '2026-07-31' and (u.cikis is null or q.ea <= u.cikis)),
 d as (select e.*, (select min(i) from pe_td where date >= e.ea) t0 from e),
 p as (select d.*, (select date from pe_td where i=d.t0-2) dm2, (select date from pe_td where i=d.t0+1) dp1, (select date from pe_td where i=d.t0+61) dp61 from d where d.t0 is not null)
 select p.*,
  (select closeadj from sh_sep s where s.permaticker=p.permaticker and s.date<=p.dm2 order by date desc limit 1) pm2,
  (select closeadj from sh_sep s where s.permaticker=p.permaticker and s.date<=p.dp1 order by date desc limit 1) pp1,
  (select s.closeadj from sh_sep s where s.permaticker=p.permaticker and s.date<=p.dp61 order by date desc limit 1) pp61,
  (select max(s.date) from sh_sep s where s.permaticker=p.permaticker and s.date<=p.dp61) dlast
 from p where p.dp61 is not null;
 insert into runner_settings(key,value) values ('pe_ev_done', now()::text) on conflict (key) do update set value=excluded.value;
 return 1;
end $$;


--
-- Name: pe_ex_build(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.pe_ex_build() RETURNS integer
    LANGUAGE plpgsql
    SET statement_timeout TO '0'
    AS $$
begin
 create table if not exists pe_ex as
 select r.permaticker, r.tier, r.ea, x.o0, x.c_1, x.v0, x.v20, x.dv20, x.nd
 from pe_r2 r join pe_ev e on e.permaticker=r.permaticker and e.ea=r.ea and e.tier=r.tier
 cross join lateral (
   select max(s.open) filter (where s.date=t0.date) o0,
          max(s.volume) filter (where s.date=t0.date) v0,
          (select s2.close from sh_sep s2 where s2.permaticker=r.permaticker and s2.date<t0.date and s2.date>=tm.date order by s2.date desc limit 1) c_1,
          avg(s.volume) filter (where s.date<t0.date) v20,
          avg(s.volume*s.close) filter (where s.date<t0.date) dv20,
          count(*) filter (where s.date<t0.date) nd
   from pe_td t0 join pe_td tm on tm.i=t0.i-20
   join sh_sep s on s.permaticker=r.permaticker and s.date between tm.date and t0.date
   where t0.i=e.t0 group by t0.date, tm.date) x;
 insert into runner_settings(key,value) values ('pe_ex_done', now()::text) on conflict (key) do update set value=excluded.value;
 return 1;
end $$;


--
-- Name: pe_i(bigint); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.pe_i(v bigint) RETURNS text
    LANGUAGE sql IMMUTABLE
    AS $$ select replace(to_char(v,'FM999,999,999'),',','.') $$;


--
-- Name: pe_n(double precision); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.pe_n(v double precision) RETURNS text
    LANGUAGE sql IMMUTABLE
    AS $$
 select case when round(v::numeric,1)<0 then '−'||replace(to_char(abs(round(v::numeric,1)),'FM9990.0'),'.',',') else replace(to_char(round(v::numeric,1),'FM9990.0'),'.',',') end $$;


--
-- Name: pe_nwt(double precision[]); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.pe_nwt(x double precision[]) RETURNS double precision
    LANGUAGE sql IMMUTABLE
    AS $$
 with a as (select v, ord from unnest(x) with ordinality t(v,ord)),
 m as (select avg(v) mu, count(*)::float n from a),
 g0 as (select sum((a.v-m.mu)^2)/max(m.n) g0 from a cross join m),
 g1 as (select sum((a1.v-m.mu)*(a2.v-m.mu))/max(m.n) g1 from a a1 join a a2 on a2.ord=a1.ord+1 cross join m)
 select m.mu/sqrt((g0.g0+coalesce(g1.g1,0))/m.n) from m, g0, g1 $$;


--
-- Name: pe_olc_page(text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.pe_olc_page(tr text) RETURNS jsonb
    LANGUAGE plpgsql STABLE
    AS $$
declare tip text; lo int; hi int; n10 int; a10 int; n1 int; a1 int; tear jsonb; ex jsonb; ex2 jsonb; tbls jsonb; lab text := initcap(tr);
begin
 select round((percentile_cont(0.01) within group (order by drift))::numeric*100), round((percentile_cont(0.99) within group (order by drift))::numeric*100),
  count(*) filter (where dec=10), count(*) filter (where dec=10 and dw<>drift), count(*) filter (where dec=1), count(*) filter (where dec=1 and dw<>drift)
 into lo, hi, n10, a10, n1, a1 from pe_r4 where tier=tr;
 tip := 'Her olayın 60 günlük sonucu '||tr||' ortalamasıyla karşılaştırılır. Tüm '||tr||' olayları içinde en üst %1 (ortalamayı +%'||hi||'''den fazla geçen) ve en alt %1 (−%'||abs(lo)||'''den kötü) olaylar çıkarıldı. En iyi %10''dan '||pe_i(a10)||' olay ('||pe_i(n10)||'''de), en kötü %10''dan '||pe_i(a1)||' olay ('||pe_i(n1)||'''de).';
 tear := pe_tear3(tr);
 with d as (
  select t.date, coalesce(c.r,0) s, coalesce(c2.r,0) s2
  from pe_td t left join pe_ctd2x c on c.tier=tr and c.dec=10 and c.date=t.date
  left join pe_ctd2x c2 on c2.tier=tr and c2.dec=1 and c2.date=t.date
  join pe_idx x on x.tier=tr and x.date=t.date
  where t.date >= (select min(date) from pe_ctd2 where tier=tr) and t.date <= (select max(date) from pe_ctd2 where tier=tr)),
 e as (select date, exp(sum(ln(1+s)) over (order by date)) es, exp(sum(ln(1+s2)) over (order by date)) es2 from d),
 m as (select to_char(date,'YYYY-MM') x, (array_agg(es order by date desc))[1] a, (array_agg(es2 order by date desc))[1] b from e group by 1)
 select jsonb_agg(round(a::numeric,4) order by x), jsonb_agg(round(b::numeric,4) order by x) into ex, ex2 from m;
 tear := jsonb_set(jsonb_set(jsonb_set(tear,'{series,eqx}',ex),'{series,eq2x}',ex2),'{meta,xtip}',to_jsonb(tip));
 with x as (select r.*, e.pp61/e.pp1-1 g from pe_r4 r join pe_ev2 e on e.permaticker=r.permaticker and e.ea=r.ea and e.tier=r.tier where r.tier=tr),
 dd as (select dec, avg(ear)*100 e,
   avg(drift) filter (where per='ana')*100 a, avg(drift) filter (where per='kontrol')*100 k,
   avg((g>0)::int) filter (where per='ana')*100 wa, avg((g>0)::int) filter (where per='kontrol')*100 wk,
   avg(drift) filter (where per='ana' and dw=drift)*100 ax, avg(drift) filter (where per='kontrol' and dw=drift)*100 kx from x group by dec),
 yy as (select extract(year from d0d)::int y, count(*) n, avg((g>0)::int)*100 w, avg((drift>0)::int)*100 o from x where dec=10 group by 1)
 select jsonb_build_array(
  jsonb_build_object('title','Açıklama tepkisine göre 10 dilim (en iyiden en kötüye)',
   'head', jsonb_build_array(jsonb_build_array('',1), jsonb_build_array('Açıklama tepkisi',1), jsonb_build_array('Sonraki 60 gün, '||tr||' ortalamasına göre',2), jsonb_build_array('60 günde yükselen (win rate)',2), jsonb_build_array('Uç değerlerden arındırılmış',2,tip)),
   'cols', jsonb_build_array('Dilim','−1. → +1. gün kapanışı','2004–2015','2016–2026','2004–2015','2016–2026','2004–2015','2016–2026'),
   'split', 6,
   'rows', (select jsonb_agg(jsonb_build_array(case dec when 1 then '1 (en kötü)' when 10 then '10 (en iyi)' else dec::text end, pe_p(e), pe_p(a), pe_p(k), '%'||round(wa)::int, '%'||round(wk)::int, pe_p(ax), pe_p(kx)) order by dec desc) from dd)),
  jsonb_build_object('title','En iyi %10: yıllara göre win rate',
   'cols', jsonb_build_array('Yıl','Olay','60 günde yükselen',lab||' ortalamasını geçen'),
   'rows', (select jsonb_agg(jsonb_build_array(case y when 2004 then '2004 (Eyl–Ara)' when 2026 then '2026 (Oca–Tem)' else y::text end, pe_i(n), '%'||round(w)::int, '%'||round(o)::int) order by y) from yy)))
 into tbls;
 return jsonb_build_object(
  'ozet', 'Bilanço açıklamasına en güçlü ve en zayıf tepki veren %10''luk '||tr||' hisseleri 60 gün tutuyoruz. '||lab||' ortalamasıyla karşılaştırıyoruz.',
  'tear', tear,
  'yontem', jsonb_build_array(
    jsonb_build_array('Evren','ABD '||tr||' cap: her yıl mayıs sonunda piyasa değerine göre sıralanan '||tr||' grubu (S&P 500 hariç). Açıklama günü grupta olan hisseler.'),
    jsonb_build_array('Olay','Çeyrek bilanço açıklaması (SEC 8-K, madde 2.02). 8-K bulunmayan çeyrekler dışarıda.'),
    jsonb_build_array('0. gün','Piyasanın haberi ilk gördüğü işlem günü. 8-K saati 16:00 (New York) ve sonrasıysa ertesi işlem günü. Saati olmayan %2 olayda iki günden adet hacmi yüksek olan.'),
    jsonb_build_array('Tepki','−1. günden +1. güne 3 günlük hisse getirisi, eksi '||tr||' ortalaması.'),
    jsonb_build_array('Sıralama','Her çeyrek olaylar tepkiye göre 10 dilime ayrılır. En iyi %10 = en büyük tepki.'),
    jsonb_build_array('Portföy','En iyi %10 ve en kötü %10 ayrı portföy. Her hisse +1. gün kapanışında eşit tutarla alınır, 60 işlem günü tutulur. Sonra ağırlıklara dokunulmaz.'),
    jsonb_build_array('Benchmark',lab||' hisselerinin eşit ağırlıklı ortalaması (her gün). Sağlama: tüm bilançolar aynı yöntemle tutulunca getiri benchmark''la aynı çıkıyor.'),
    jsonb_build_array('Borsadan çıkan','Son fiyatına kadar sayılır.'),
    jsonb_build_array('Dönem','Eyl 2004 – Eki 2026. Ana dönem 2004–2015, kontrol 2016–2026.'),
    jsonb_build_array('Maliyet','Yok.'),
    jsonb_build_array('Veri','Sharadar fiyat ve açıklama tarihleri; SEC 8-K saatleri.'),
    jsonb_build_array('Uç değerlerden arındırılmış','60 günlük sonucu en üst ve en alt %1''de olan olaylar çıkarılınca aynı portföy.')),
  'tables', tbls);
end $$;


--
-- Name: pe_olc_pagen(text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.pe_olc_pagen(tr text) RETURNS jsonb
    LANGUAGE plpgsql STABLE
    AS $$
declare tip text; lo int; hi int; n10 int; a10 int; n1 int; a1 int; tear jsonb; ex jsonb; ex2 jsonb; tbls jsonb; lab text := initcap(tr);
begin
 select round((percentile_cont(0.01) within group (order by drift))::numeric*100), round((percentile_cont(0.99) within group (order by drift))::numeric*100),
  count(*) filter (where dec=10), count(*) filter (where dec=10 and dw<>drift), count(*) filter (where dec=1), count(*) filter (where dec=1 and dw<>drift)
 into lo, hi, n10, a10, n1, a1 from pe_r4n where tier=tr;
 tip := 'Her olayın 60 günlük sonucu '||tr||' ortalamasıyla karşılaştırılır. Tüm '||tr||' olayları içinde en üst %1 (ortalamayı +%'||hi||'''den fazla geçen) ve en alt %1 (−%'||abs(lo)||'''den kötü) olaylar çıkarıldı. En iyi %10''dan '||pe_i(a10)||' olay ('||pe_i(n10)||'''de), en kötü %10''dan '||pe_i(a1)||' olay ('||pe_i(n1)||'''de).';
 tear := pe_tear3n(tr);
 with d as (
  select t.date, coalesce(c.r,0) s, coalesce(c2.r,0) s2
  from pe_td t left join pe_ctd2xn c on c.tier=tr and c.dec=10 and c.date=t.date
  left join pe_ctd2xn c2 on c2.tier=tr and c2.dec=1 and c2.date=t.date
  join pe_idx x on x.tier=tr and x.date=t.date
  where t.date >= (select min(date) from pe_ctd2n where tier=tr) and t.date <= (select max(date) from pe_ctd2n where tier=tr)),
 e as (select date, exp(sum(ln(1+s)) over (order by date)) es, exp(sum(ln(1+s2)) over (order by date)) es2 from d),
 m as (select to_char(date,'YYYY-MM') x, (array_agg(es order by date desc))[1] a, (array_agg(es2 order by date desc))[1] b from e group by 1)
 select jsonb_agg(round(a::numeric,4) order by x), jsonb_agg(round(b::numeric,4) order by x) into ex, ex2 from m;
 tear := jsonb_set(jsonb_set(jsonb_set(tear,'{series,eqx}',ex),'{series,eq2x}',ex2),'{meta,xtip}',to_jsonb(tip));
 with x as (select r.*, e.pp61/e.pp1-1 g from pe_r4n r join pe_ev2n e on e.permaticker=r.permaticker and e.ea=r.ea and e.tier=r.tier where r.tier=tr),
 dd as (select dec, avg(ear)*100 e,
   avg(drift) filter (where per='ana')*100 a, avg(drift) filter (where per='kontrol')*100 k,
   avg((g>0)::int) filter (where per='ana')*100 wa, avg((g>0)::int) filter (where per='kontrol')*100 wk,
   avg(drift) filter (where per='ana' and dw=drift)*100 ax, avg(drift) filter (where per='kontrol' and dw=drift)*100 kx from x group by dec),
 yy as (select extract(year from d0d)::int y, count(*) n, avg((g>0)::int)*100 w, avg((drift>0)::int)*100 o from x where dec=10 group by 1)
 select jsonb_build_array(
  jsonb_build_object('title','Açıklama tepkisine göre 10 dilim (en iyiden en kötüye)',
   'head', jsonb_build_array(jsonb_build_array('',1), jsonb_build_array('Açıklama tepkisi',1), jsonb_build_array('Sonraki 60 gün, '||tr||' ortalamasına göre',2), jsonb_build_array('60 günde yükselen (win rate)',2), jsonb_build_array('Uç değerlerden arındırılmış',2,tip)),
   'cols', jsonb_build_array('Dilim','−1. → +1. gün kapanışı','2004–2015','2016–2026','2004–2015','2016–2026','2004–2015','2016–2026'),
   'split', 6,
   'rows', (select jsonb_agg(jsonb_build_array(case dec when 1 then '1 (en kötü)' when 10 then '10 (en iyi)' else dec::text end, pe_p(e), pe_p(a), pe_p(k), '%'||round(wa)::int, '%'||round(wk)::int, pe_p(ax), pe_p(kx)) order by dec desc) from dd)),
  jsonb_build_object('title','En iyi %10: yıllara göre win rate',
   'cols', jsonb_build_array('Yıl','Olay','60 günde yükselen',lab||' ortalamasını geçen'),
   'rows', (select jsonb_agg(jsonb_build_array(case y when 2004 then '2004 (Eyl–Ara)' when 2026 then '2026 (Oca–Tem)' else y::text end, pe_i(n), '%'||round(w)::int, '%'||round(o)::int) order by y) from yy)))
 into tbls;
 return jsonb_build_object(
  'ozet', 'Bilanço açıklamasına en güçlü ve en zayıf tepki veren %10''luk '||tr||' hisseleri 60 gün tutuyoruz. '||lab||' ortalamasıyla karşılaştırıyoruz.',
  'tear', tear,
  'yontem', jsonb_build_array(
    jsonb_build_array('Evren','ABD '||tr||' cap: her yıl mayıs sonunda piyasa değerine göre sıralanan '||tr||' grubu (S&P 500 hariç). Açıklama günü grupta olan hisseler.'),
    jsonb_build_array('Olay','Çeyrek bilanço açıklaması (SEC 8-K, madde 2.02). 8-K bulunmayan çeyrekler dışarıda.'),
    jsonb_build_array('0. gün','Piyasanın haberi ilk gördüğü işlem günü. 8-K saati 16:00 (New York) ve sonrasıysa ertesi işlem günü. Saati olmayan %2 olayda iki günden adet hacmi yüksek olan.'),
    jsonb_build_array('Tepki','−1. günden +1. güne 3 günlük hisse getirisi, eksi '||tr||' ortalaması.'),
    jsonb_build_array('Sıralama','Her çeyrek olaylar tepkiye göre 10 dilime ayrılır. En iyi %10 = en büyük tepki.'),
    jsonb_build_array('Portföy','En iyi %10 ve en kötü %10 ayrı portföy. Her hisse +1. gün kapanışında eşit tutarla alınır, 60 işlem günü tutulur. Sonra ağırlıklara dokunulmaz.'),
    jsonb_build_array('Benchmark',lab||' hisselerinin eşit ağırlıklı ortalaması (her gün). Sağlama: tüm bilançolar aynı yöntemle tutulunca getiri benchmark''la aynı çıkıyor.'),
    jsonb_build_array('Borsadan çıkan','Son fiyatına kadar sayılır.'),
    jsonb_build_array('Dönem','Eyl 2004 – Eki 2026. Ana dönem 2004–2015, kontrol 2016–2026.'),
    jsonb_build_array('Maliyet','Yok.'),
    jsonb_build_array('Veri','Sharadar fiyat ve açıklama tarihleri; SEC 8-K saatleri.'),
    jsonb_build_array('Uç değerlerden arındırılmış','60 günlük sonucu en üst ve en alt %1''de olan olaylar çıkarılınca aynı portföy.')),
  'tables', tbls);
end $$;


--
-- Name: pe_p(double precision, integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.pe_p(v double precision, d integer DEFAULT 1) RETURNS text
    LANGUAGE sql IMMUTABLE
    AS $$
 select case when v is null then '' when round(v::numeric,d)<0 then '−%'||replace(to_char(abs(round(v::numeric,d)), case when d=1 then 'FM9990.0' else 'FM9990.00' end),'.',',')
 else '%'||replace(to_char(round(v::numeric,d), case when d=1 then 'FM9990.0' else 'FM9990.00' end),'.',',') end $$;


--
-- Name: pe_page(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.pe_page() RETURNS jsonb
    LANGUAGE sql STABLE
    AS $$
with tl(tier,lab,o) as (values ('micro','Micro',1),('small','Small',2),('mid','Mid',3)),
pl(per,lab) as (values ('ana','2004–2015'),('kontrol','2016–2026')),
st as (select tier, per, count(*) nq, avg(s_raw)*100 r, pe_nwt(array_agg(s_raw order by qtr)) tr, avg(s_w)*100 w, pe_nwt(array_agg(s_w order by qtr)) tw,
  avg(s_md)*100 m, pe_nwt(array_agg(s_md order by qtr)) tm, avg((s_w>0)::int)*100 pz,
  avg(l_w)*100 l, pe_nwt(array_agg(l_w order by qtr)) tl_, avg(sh_w)*100 s, pe_nwt(array_agg(sh_w order by qtr)) ts
  from pe_qs3 group by 1,2),
nn as (select tier, per, count(*) n from pe_r3 group by 1,2),
t1 as (select jsonb_build_object('section','Özet','title','En iyi − en kötü dilim farkı (+2…+61. gün, grup üstü getiri, çeyrek ortalaması)',
  'cols',jsonb_build_array('Grup','Dönem','Ortalama','t','Kırpılmış ortalama','t','Medyan','t','Farkın pozitif olduğu çeyrek','Olay'),
  'rows',jsonb_agg(jsonb_build_array(tl.lab, pl.lab, pe_p(r), pe_n(tr), pe_p(w), pe_n(tw), pe_p(m), pe_n(tm), '%'||round(pz)::int, pe_i(nn.n)) order by tl.o, st.per)) j
  from st join tl using (tier) join pl using (per) join nn using (tier,per)),
t2 as (select jsonb_build_object('section','Özet','title','Uzun ve kısa taraf ayrı ayrı (kırpılmış ortalama, grup üstü)',
  'cols',jsonb_build_array('Grup','Dönem','En iyi tepki dilimi (al)','t','En kötü tepki dilimi (açığa sat)','t'),
  'rows',jsonb_agg(jsonb_build_array(tl.lab, pl.lab, pe_p(l), pe_n(tl_), pe_p(s), pe_n(ts)) order by tl.o, st.per)) j
  from st join tl using (tier) join pl using (per)),
dd as (select tier, per, dec, count(*) n, avg(ear)*100 e, avg(drift)*100 r, avg(dw)*100 w, percentile_cont(0.5) within group (order by drift)*100 m, avg((drift>0)::int)*100 pz from pe_r3 group by 1,2,3),
t3 as (select tl.o, pl.per, jsonb_build_object('section',tl.lab,'title','Açıklama tepkisine göre dilimler, '||pl.lab,
  'cols',jsonb_build_array('Dilim','Açıklama tepkisi (−1…+1 gün)','60 gün ortalama','60 gün kırpılmış','60 gün medyan','60 günde grubu geçen','Olay'),
  'rows',jsonb_agg(jsonb_build_array(case dec when 1 then '1 (en kötü)' when 10 then '10 (en iyi)' else dec::text end, pe_p(e), pe_p(r), pe_p(w), pe_p(m), '%'||round(pz)::int, pe_i(n)) order by dec)) j
  from dd join tl using (tier) join pl using (per) group by tl.o, tl.lab, pl.per, pl.lab),
yy as (select tier, extract(year from qtr)::int yr, avg(s_w)*100 s, avg(l_w)*100 l, avg(sh_w)*100 sh from pe_qs3 group by 1,2),
yn as (select tier, extract(year from ea)::int yr, count(*) n from pe_r3 group by 1,2),
t4 as (select tl.o, jsonb_build_object('section',tl.lab,'title','Yıllara göre (kırpılmış, 60 gün)',
  'cols',jsonb_build_array('Yıl','En iyi − en kötü','En iyi dilim','En kötü dilim','Olay'),
  'rows',jsonb_agg(jsonb_build_array(case yy.yr when 2004 then '2004 (Eyl–Ara)' when 2026 then '2026 (Oca–Tem)' else yy.yr::text end, pe_p(s), pe_p(l), pe_p(sh), pe_i(yn.n)) order by yy.yr)) j
  from yy join tl using (tier) join yn using (tier,yr) group by tl.o, tl.lab),
cs as (select jsonb_build_object('title','En iyi − en kötü dilim, 60 gün, kümülatif (kırpılmış)','note','Her çeyreğin farkı üst üste toplanır; yükselen çizgi = fark kalıcı.',
  'charts',jsonb_agg(c order by o)) j from (select tl.o, jsonb_build_object('title',tl.lab,'x',jsonb_agg(to_char(qtr,'YYYY "Ç"Q') order by qtr),'y',jsonb_agg(round((sum_w*100)::numeric,1) order by qtr)) c
  from (select tier, qtr, sum(s_w) over (partition by tier order by qtr) sum_w from pe_qs3) q join tl using (tier) group by tl.o, tl.lab) z),
cy as (select jsonb_build_object('title','Yıllara göre fark (en iyi − en kötü, 60 gün, kırpılmış)',
  'charts',jsonb_agg(c order by o)) j from (select tl.o, jsonb_build_object('title',tl.lab,'x',jsonb_agg(yr::text order by yr),'y',jsonb_agg(round(s::numeric,1) order by yr)) c from yy join tl using (tier) group by tl.o, tl.lab) z)
select jsonb_build_object(
 'note','Eyl 2004 – Tem 2026 açıklamaları. 0. gün = 8-K (Item 2.02) tarihinden sonraki ilk işlem günü; 8-K tarihi olmayan çeyrekler dışarıda. Açıklama tepkisi = −1…+1 gün hisse getirisi eksi aynı grubun eşit ağırlıklı getirisi. Dilimler her çeyrek, her grupta ayrı (10 dilim). 60 gün = +2…+61. gün hisse getirisi eksi grup eşit ağırlıklı getirisi; listeden çıkan hisse son fiyatına kadar sayılır. Kırpılmış = uç %1/%99 değerler sınıra çekilir. t = çeyrek farkları üzerinden Newey-West (1 gecikme). İşlem maliyeti yok.',
 'tables', (select jsonb_agg(j order by k) from (
   select 1 k, j from t1 union all select 2, j from t2
   union all select 10*o + case per when 'ana' then 1 else 2 end, j from t3
   union all select 10*o+3, j from t4) u),
 'chartSets', jsonb_build_array((select j from cs),(select j from cy))) $$;


--
-- Name: pe_page2(text, text, text, text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.pe_page2(mm text, vlab text, k text, nt text) RETURNS jsonb
    LANGUAGE sql STABLE
    AS $$
with tl(tier,lab,o) as (values ('micro','Micro',1),('small','Small',2)),
pl(per,lab) as (values ('ana','2004–2015'),('kontrol','2016–2026')),
src as (select * from pe_m1 where m=mm),
q as (select tier, per, qtr, avg(dw) filter (where dec=10) l, avg(dw) filter (where dec=1) s, avg(dw) a,
  percentile_cont(0.5) within group (order by drift) filter (where dec=10) md10 from src group by 1,2,3),
st as (select tier, per, count(*) nq, avg(l)*100 l, pe_nwt(array_agg(l order by qtr)) tl_, avg(md10)*100 md, avg(l-s)*100 f, pe_nwt(array_agg(l-s order by qtr)) tf,
  avg(a)*100 a, pe_nwt(array_agg(a order by qtr)) ta, avg((l>0)::int)*100 pz from q group by 1,2),
nn as (select tier, per, count(*) n, count(*) filter (where dec=10) n10 from src group by 1,2),
t1 as (select jsonb_build_object('section','Özet','title','En üst dilim (10) ve fark: +2…+61. gün grup üstü getiri (kırpılmış, çeyrek ortalaması)',
  'cols',jsonb_build_array('Grup','Dönem','Tüm olaylar','t','En üst dilim','t','En üst dilim medyan','En üst − en alt','t','En üst dilimin grubu geçtiği çeyrek','Olay (en üst dilim)'),
  'rows',jsonb_agg(jsonb_build_array(tl.lab, pl.lab, pe_p(a), pe_n(ta), pe_p(l), pe_n(tl_), pe_p(md), pe_p(f), pe_n(tf), '%'||round(pz)::int, pe_i(nn.n10)) order by tl.o, st.per)) j
  from st join tl using (tier) join pl using (per) join nn using (tier,per)),
dd as (select tier, per, dec, count(*) n, min(v) vmin, max(v) vmax, percentile_cont(0.5) within group (order by v) vmed, avg(drift)*100 r, avg(dw)*100 w,
  percentile_cont(0.5) within group (order by drift)*100 m, avg((drift>0)::int)*100 pz from src group by 1,2,3),
t2 as (select tl.o, pl.per, jsonb_build_object('section',tl.lab,'title',vlab||' dilimleri, '||pl.lab,
  'cols',jsonb_build_array('Dilim',vlab||' (medyan)','Aralık','60 gün ortalama','60 gün kırpılmış','60 gün medyan','60 günde grubu geçen','Olay'),
  'rows',jsonb_agg(jsonb_build_array(case dec when 1 then '1 (en küçük)' when 10 then '10 (en büyük)' else dec::text end, pe_vfmt(vmed,k), pe_vfmt(vmin,k)||' – '||pe_vfmt(vmax,k), pe_p(r), pe_p(w), pe_p(m), '%'||round(pz)::int, pe_i(n)) order by dec)) j
  from dd join tl using (tier) join pl using (per) group by tl.o, tl.lab, pl.per, pl.lab),
yy as (select tier, extract(year from qtr)::int yr, avg(l)*100 l, avg(s)*100 s, avg(l-s)*100 f from q group by 1,2),
yn as (select tier, extract(year from qtr)::int yr, count(*) filter (where dec=10) n from src group by 1,2),
t3 as (select tl.o, jsonb_build_object('section',tl.lab,'title','Yıllara göre (kırpılmış, 60 gün)',
  'cols',jsonb_build_array('Yıl','En üst dilim','En alt dilim','En üst − en alt','Olay (en üst dilim)'),
  'rows',jsonb_agg(jsonb_build_array(case yy.yr when 2004 then '2004 (Eyl–Ara)' when 2026 then '2026 (Oca–Tem)' else yy.yr::text end, pe_p(l), pe_p(s), pe_p(f), pe_i(yn.n)) order by yy.yr)) j
  from yy join tl using (tier) join yn using (tier,yr) group by tl.o, tl.lab),
cs as (select jsonb_build_object('title','En üst dilim, 60 gün grup üstü getiri, kümülatif (kırpılmış)','note','Her çeyreğin sonucu üst üste toplanır; yükselen çizgi = en üst dilim grubu sürekli geçiyor.',
  'charts',jsonb_agg(c order by o)) j from (select tl.o, jsonb_build_object('title',tl.lab,'x',jsonb_agg(to_char(qtr,'YYYY "Ç"Q') order by qtr),'y',jsonb_agg(round((cl*100)::numeric,1) order by qtr)) c
  from (select tier, qtr, sum(l) over (partition by tier order by qtr) cl from q) z join tl using (tier) group by tl.o, tl.lab) zz),
cy as (select jsonb_build_object('title','Yıllara göre en üst dilim (60 gün, kırpılmış)',
  'charts',jsonb_agg(c order by o)) j from (select tl.o, jsonb_build_object('title',tl.lab,'x',jsonb_agg(yr::text order by yr),'y',jsonb_agg(round(l::numeric,1) order by yr)) c from yy join tl using (tier) group by tl.o, tl.lab) z)
select jsonb_build_object('note', nt||' Dilimler her çeyrek ve her grupta ayrı (10 dilim). 60 gün = +2…+61. gün hisse getirisi eksi aynı grubun eşit ağırlıklı getirisi; listeden çıkan hisse son fiyatına kadar sayılır. Kırpılmış = uç %1/%99 değerler sınıra çekilir. t = çeyrek sonuçları üzerinden Newey-West (1 gecikme). Açıklama tarihi = 8-K (Item 2.02); 0. gün = bu tarihten sonraki ilk işlem günü. Eyl 2004 – Tem 2026. İşlem maliyeti yok.',
 'tables',(select jsonb_agg(j order by kk) from (select 1 kk, j from t1 union all select 10*o + case per when 'ana' then 1 else 2 end, j from t2 union all select 10*o+3, j from t3) u),
 'chartSets', jsonb_build_array((select j from cs),(select j from cy))) $$;


--
-- Name: pe_page3(text, text, text, text, text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.pe_page3(mm text, vlab text, k text, nt text, tr text) RETURNS jsonb
    LANGUAGE sql STABLE
    AS $$
with tl(tier,lab,o) as (values ('micro','Micro',1),('small','Small',2)),
pl(per,lab) as (values ('ana','2004–2015'),('kontrol','2016–2026')),
src as (select * from pe_m1 where m=mm and tier=tr),
q as (select tier, per, qtr, avg(dw) filter (where dec=10) l, avg(dw) filter (where dec=1) s, avg(dw) a,
  percentile_cont(0.5) within group (order by drift) filter (where dec=10) md10 from src group by 1,2,3),
st as (select tier, per, count(*) nq, avg(l)*100 l, pe_nwt(array_agg(l order by qtr)) tl_, avg(md10)*100 md, avg(l-s)*100 f, pe_nwt(array_agg(l-s order by qtr)) tf,
  avg(a)*100 a, pe_nwt(array_agg(a order by qtr)) ta, avg((l>0)::int)*100 pz from q group by 1,2),
nn as (select tier, per, count(*) n, count(*) filter (where dec=10) n10 from src group by 1,2),
t1 as (select jsonb_build_object('section','Özet','title','En üst dilim (10) ve fark: +2…+61. gün grup üstü getiri (kırpılmış, çeyrek ortalaması)',
  'cols',jsonb_build_array('Grup','Dönem','Tüm olaylar','t','En üst dilim','t','En üst dilim medyan','En üst − en alt','t','En üst dilimin grubu geçtiği çeyrek','Olay (en üst dilim)'),
  'rows',jsonb_agg(jsonb_build_array(tl.lab, pl.lab, pe_p(a), pe_n(ta), pe_p(l), pe_n(tl_), pe_p(md), pe_p(f), pe_n(tf), '%'||round(pz)::int, pe_i(nn.n10)) order by tl.o, st.per)) j
  from st join tl using (tier) join pl using (per) join nn using (tier,per)),
dd as (select tier, per, dec, count(*) n, min(v) vmin, max(v) vmax, percentile_cont(0.5) within group (order by v) vmed, avg(drift)*100 r, avg(dw)*100 w,
  percentile_cont(0.5) within group (order by drift)*100 m, avg((drift>0)::int)*100 pz from src group by 1,2,3),
t2 as (select tl.o, pl.per, jsonb_build_object('section',tl.lab,'title',vlab||' dilimleri, '||pl.lab,
  'cols',jsonb_build_array('Dilim',vlab||' (medyan)','Aralık','60 gün ortalama','60 gün kırpılmış','60 gün medyan','60 günde grubu geçen','Olay'),
  'rows',jsonb_agg(jsonb_build_array(case dec when 1 then '1 (en küçük)' when 10 then '10 (en büyük)' else dec::text end, pe_vfmt(vmed,k), pe_vfmt(vmin,k)||' – '||pe_vfmt(vmax,k), pe_p(r), pe_p(w), pe_p(m), '%'||round(pz)::int, pe_i(n)) order by dec)) j
  from dd join tl using (tier) join pl using (per) group by tl.o, tl.lab, pl.per, pl.lab),
yy as (select tier, extract(year from qtr)::int yr, avg(l)*100 l, avg(s)*100 s, avg(l-s)*100 f from q group by 1,2),
yn as (select tier, extract(year from qtr)::int yr, count(*) filter (where dec=10) n from src group by 1,2),
t3 as (select tl.o, jsonb_build_object('section',tl.lab,'title','Yıllara göre (kırpılmış, 60 gün)',
  'cols',jsonb_build_array('Yıl','En üst dilim','En alt dilim','En üst − en alt','Olay (en üst dilim)'),
  'rows',jsonb_agg(jsonb_build_array(case yy.yr when 2004 then '2004 (Eyl–Ara)' when 2026 then '2026 (Oca–Tem)' else yy.yr::text end, pe_p(l), pe_p(s), pe_p(f), pe_i(yn.n)) order by yy.yr)) j
  from yy join tl using (tier) join yn using (tier,yr) group by tl.o, tl.lab),
cs as (select jsonb_build_object('title','En üst dilim, 60 gün grup üstü getiri, kümülatif (kırpılmış)','note','Her çeyreğin sonucu üst üste toplanır; yükselen çizgi = en üst dilim grubu sürekli geçiyor.',
  'charts',jsonb_agg(c order by o)) j from (select tl.o, jsonb_build_object('title',tl.lab,'x',jsonb_agg(to_char(qtr,'YYYY "Ç"Q') order by qtr),'y',jsonb_agg(round((cl*100)::numeric,1) order by qtr)) c
  from (select tier, qtr, sum(l) over (partition by tier order by qtr) cl from q) z join tl using (tier) group by tl.o, tl.lab) zz),
cy as (select jsonb_build_object('title','Yıllara göre en üst dilim (60 gün, kırpılmış)',
  'charts',jsonb_agg(c order by o)) j from (select tl.o, jsonb_build_object('title',tl.lab,'x',jsonb_agg(yr::text order by yr),'y',jsonb_agg(round(l::numeric,1) order by yr)) c from yy join tl using (tier) group by tl.o, tl.lab) z)
select jsonb_build_object('note', nt||' Dilimler her çeyrek ve her grupta ayrı (10 dilim). 60 gün = +2…+61. gün hisse getirisi eksi aynı grubun eşit ağırlıklı getirisi; listeden çıkan hisse son fiyatına kadar sayılır. Kırpılmış = uç %1/%99 değerler sınıra çekilir. t = çeyrek sonuçları üzerinden Newey-West (1 gecikme). Açıklama tarihi = 8-K (Item 2.02); 0. gün = bu tarihten sonraki ilk işlem günü. Eyl 2004 – Tem 2026. İşlem maliyeti yok.',
 'tables',(select jsonb_agg(j order by kk) from (select 1 kk, j from t1 union all select 10*o + case per when 'ana' then 1 else 2 end, j from t2 union all select 10*o+3, j from t3) u),
 'chartSets', jsonb_build_array((select j from cs),(select j from cy))) $$;


--
-- Name: pe_page_t(text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.pe_page_t(tr text) RETURNS jsonb
    LANGUAGE sql STABLE
    AS $$
with tl as (select * from (values ('micro','Micro',1),('small','Small',2),('mid','Mid',3)) z(tier,lab,o) where tier=tr),
pl(per,lab) as (values ('ana','2004–2015'),('kontrol','2016–2026')),
st as (select tier, per, count(*) nq, avg(s_raw)*100 r, pe_nwt(array_agg(s_raw order by qtr)) tr, avg(s_w)*100 w, pe_nwt(array_agg(s_w order by qtr)) tw,
  avg(s_md)*100 m, pe_nwt(array_agg(s_md order by qtr)) tm, avg((s_w>0)::int)*100 pz,
  avg(l_w)*100 l, pe_nwt(array_agg(l_w order by qtr)) tl_, avg(sh_w)*100 s, pe_nwt(array_agg(sh_w order by qtr)) ts
  from pe_qs3 group by 1,2),
nn as (select tier, per, count(*) n from pe_r3 group by 1,2),
t1 as (select jsonb_build_object('section','Özet','title','En iyi − en kötü dilim farkı (+2…+61. gün, grup üstü getiri, çeyrek ortalaması)',
  'cols',jsonb_build_array('Grup','Dönem','Ortalama','t','Kırpılmış ortalama','t','Medyan','t','Farkın pozitif olduğu çeyrek','Olay'),
  'rows',jsonb_agg(jsonb_build_array(tl.lab, pl.lab, pe_p(r), pe_n(tr), pe_p(w), pe_n(tw), pe_p(m), pe_n(tm), '%'||round(pz)::int, pe_i(nn.n)) order by tl.o, st.per)) j
  from st join tl using (tier) join pl using (per) join nn using (tier,per)),
t2 as (select jsonb_build_object('section','Özet','title','Uzun ve kısa taraf ayrı ayrı (kırpılmış ortalama, grup üstü)',
  'cols',jsonb_build_array('Grup','Dönem','En iyi tepki dilimi (al)','t','En kötü tepki dilimi (açığa sat)','t'),
  'rows',jsonb_agg(jsonb_build_array(tl.lab, pl.lab, pe_p(l), pe_n(tl_), pe_p(s), pe_n(ts)) order by tl.o, st.per)) j
  from st join tl using (tier) join pl using (per)),
dd as (select tier, per, dec, count(*) n, avg(ear)*100 e, avg(drift)*100 r, avg(dw)*100 w, percentile_cont(0.5) within group (order by drift)*100 m, avg((drift>0)::int)*100 pz from pe_r3 group by 1,2,3),
t3 as (select tl.o, pl.per, jsonb_build_object('section',tl.lab,'title','Açıklama tepkisine göre dilimler, '||pl.lab,
  'cols',jsonb_build_array('Dilim','Açıklama tepkisi (−1…+1 gün)','60 gün ortalama','60 gün kırpılmış','60 gün medyan','60 günde grubu geçen','Olay'),
  'rows',jsonb_agg(jsonb_build_array(case dec when 1 then '1 (en kötü)' when 10 then '10 (en iyi)' else dec::text end, pe_p(e), pe_p(r), pe_p(w), pe_p(m), '%'||round(pz)::int, pe_i(n)) order by dec)) j
  from dd join tl using (tier) join pl using (per) group by tl.o, tl.lab, pl.per, pl.lab),
yy as (select tier, extract(year from qtr)::int yr, avg(s_w)*100 s, avg(l_w)*100 l, avg(sh_w)*100 sh from pe_qs3 group by 1,2),
yn as (select tier, extract(year from ea)::int yr, count(*) n from pe_r3 group by 1,2),
t4 as (select tl.o, jsonb_build_object('section',tl.lab,'title','Yıllara göre (kırpılmış, 60 gün)',
  'cols',jsonb_build_array('Yıl','En iyi − en kötü','En iyi dilim','En kötü dilim','Olay'),
  'rows',jsonb_agg(jsonb_build_array(case yy.yr when 2004 then '2004 (Eyl–Ara)' when 2026 then '2026 (Oca–Tem)' else yy.yr::text end, pe_p(s), pe_p(l), pe_p(sh), pe_i(yn.n)) order by yy.yr)) j
  from yy join tl using (tier) join yn using (tier,yr) group by tl.o, tl.lab),
cs as (select jsonb_build_object('title','En iyi − en kötü dilim, 60 gün, kümülatif (kırpılmış)','note','Her çeyreğin farkı üst üste toplanır; yükselen çizgi = fark kalıcı.',
  'charts',jsonb_agg(c order by o)) j from (select tl.o, jsonb_build_object('title',tl.lab,'x',jsonb_agg(to_char(qtr,'YYYY "Ç"Q') order by qtr),'y',jsonb_agg(round((sum_w*100)::numeric,1) order by qtr)) c
  from (select tier, qtr, sum(s_w) over (partition by tier order by qtr) sum_w from pe_qs3) q join tl using (tier) group by tl.o, tl.lab) z),
cy as (select jsonb_build_object('title','Yıllara göre fark (en iyi − en kötü, 60 gün, kırpılmış)',
  'charts',jsonb_agg(c order by o)) j from (select tl.o, jsonb_build_object('title',tl.lab,'x',jsonb_agg(yr::text order by yr),'y',jsonb_agg(round(s::numeric,1) order by yr)) c from yy join tl using (tier) group by tl.o, tl.lab) z)
select jsonb_build_object(
 'note','Eyl 2004 – Tem 2026 açıklamaları. 0. gün = 8-K (Item 2.02) tarihinden sonraki ilk işlem günü; 8-K tarihi olmayan çeyrekler dışarıda. Açıklama tepkisi = −1…+1 gün hisse getirisi eksi aynı grubun eşit ağırlıklı getirisi. Dilimler her çeyrek, her grupta ayrı (10 dilim). 60 gün = +2…+61. gün hisse getirisi eksi grup eşit ağırlıklı getirisi; listeden çıkan hisse son fiyatına kadar sayılır. Kırpılmış = uç %1/%99 değerler sınıra çekilir. t = çeyrek farkları üzerinden Newey-West (1 gecikme). İşlem maliyeti yok.',
 'tables', (select jsonb_agg(j order by k) from (
   select 1 k, j from t1 union all select 2, j from t2
   union all select 10*o + case per when 'ana' then 1 else 2 end, j from t3
   union all select 10*o+3, j from t4) u),
 'chartSets', jsonb_build_array((select j from cs),(select j from cy))) $$;


--
-- Name: pe_page_t4(text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.pe_page_t4(tr text) RETURNS jsonb
    LANGUAGE sql STABLE
    AS $$
with tl as (select * from (values ('micro','Micro',1),('small','Small',2),('mid','Mid',3)) z(tier,lab,o) where tier=tr),
pl(per,lab) as (values ('ana','2004–2015'),('kontrol','2016–2026')),
st as (select tier, per, count(*) nq, avg(s_raw)*100 r, pe_nwt(array_agg(s_raw order by qtr)) tr, avg(s_w)*100 w, pe_nwt(array_agg(s_w order by qtr)) tw,
  avg(s_md)*100 m, pe_nwt(array_agg(s_md order by qtr)) tm, avg((s_w>0)::int)*100 pz,
  avg(l_w)*100 l, pe_nwt(array_agg(l_w order by qtr)) tl_, avg(sh_w)*100 s, pe_nwt(array_agg(sh_w order by qtr)) ts
  from pe_qs4 group by 1,2),
nn as (select tier, per, count(*) n from pe_r4 group by 1,2),
t1 as (select jsonb_build_object('section','Özet','title','En iyi − en kötü dilim farkı (+2…+61. gün, grup üstü getiri, çeyrek ortalaması)',
  'cols',jsonb_build_array('Grup','Dönem','Ortalama','t','Kırpılmış ortalama','t','Medyan','t','Farkın pozitif olduğu çeyrek','Olay'),
  'rows',jsonb_agg(jsonb_build_array(tl.lab, pl.lab, pe_p(r), pe_n(tr), pe_p(w), pe_n(tw), pe_p(m), pe_n(tm), '%'||round(pz)::int, pe_i(nn.n)) order by tl.o, st.per)) j
  from st join tl using (tier) join pl using (per) join nn using (tier,per)),
t2 as (select jsonb_build_object('section','Özet','title','Uzun ve kısa taraf ayrı ayrı (kırpılmış ortalama, grup üstü)',
  'cols',jsonb_build_array('Grup','Dönem','En iyi tepki dilimi (al)','t','En kötü tepki dilimi (açığa sat)','t'),
  'rows',jsonb_agg(jsonb_build_array(tl.lab, pl.lab, pe_p(l), pe_n(tl_), pe_p(s), pe_n(ts)) order by tl.o, st.per)) j
  from st join tl using (tier) join pl using (per)),
dd as (select tier, per, dec, count(*) n, avg(ear)*100 e, avg(drift)*100 r, avg(dw)*100 w, percentile_cont(0.5) within group (order by drift)*100 m, avg((drift>0)::int)*100 pz from pe_r4 group by 1,2,3),
t3 as (select tl.o, pl.per, jsonb_build_object('section',tl.lab,'title','Açıklama tepkisine göre dilimler, '||pl.lab,
  'cols',jsonb_build_array('Dilim','Açıklama tepkisi (−1…+1 gün)','60 gün ortalama','60 gün kırpılmış','60 gün medyan','60 günde grubu geçen','Olay'),
  'rows',jsonb_agg(jsonb_build_array(case dec when 1 then '1 (en kötü)' when 10 then '10 (en iyi)' else dec::text end, pe_p(e), pe_p(r), pe_p(w), pe_p(m), '%'||round(pz)::int, pe_i(n)) order by dec)) j
  from dd join tl using (tier) join pl using (per) group by tl.o, tl.lab, pl.per, pl.lab),
yy as (select tier, extract(year from qtr)::int yr, avg(s_w)*100 s, avg(l_w)*100 l, avg(sh_w)*100 sh from pe_qs4 group by 1,2),
yn as (select tier, extract(year from ea)::int yr, count(*) n from pe_r4 group by 1,2),
t4 as (select tl.o, jsonb_build_object('section',tl.lab,'title','Yıllara göre (kırpılmış, 60 gün)',
  'cols',jsonb_build_array('Yıl','En iyi − en kötü','En iyi dilim','En kötü dilim','Olay'),
  'rows',jsonb_agg(jsonb_build_array(case yy.yr when 2004 then '2004 (Eyl–Ara)' when 2026 then '2026 (Oca–Tem)' else yy.yr::text end, pe_p(s), pe_p(l), pe_p(sh), pe_i(yn.n)) order by yy.yr)) j
  from yy join tl using (tier) join yn using (tier,yr) group by tl.o, tl.lab),
cs as (select jsonb_build_object('title','En iyi − en kötü dilim, 60 gün, kümülatif (kırpılmış)','note','Her çeyreğin farkı üst üste toplanır; yükselen çizgi = fark kalıcı.',
  'charts',jsonb_agg(c order by o)) j from (select tl.o, jsonb_build_object('title',tl.lab,'x',jsonb_agg(to_char(qtr,'YYYY "Ç"Q') order by qtr),'y',jsonb_agg(round((sum_w*100)::numeric,1) order by qtr)) c
  from (select tier, qtr, sum(s_w) over (partition by tier order by qtr) sum_w from pe_qs4) q join tl using (tier) group by tl.o, tl.lab) z),
cy as (select jsonb_build_object('title','Yıllara göre fark (en iyi − en kötü, 60 gün, kırpılmış)',
  'charts',jsonb_agg(c order by o)) j from (select tl.o, jsonb_build_object('title',tl.lab,'x',jsonb_agg(yr::text order by yr),'y',jsonb_agg(round(s::numeric,1) order by yr)) c from yy join tl using (tier) group by tl.o, tl.lab) z)
select jsonb_build_object(
 'note','Eyl 2004 – Tem 2026 açıklamaları. 0. gün = piyasanın haberi ilk gördüğü işlem günü (SEC 8-K saati 16:00 sonrasıysa ertesi gün); 8-K tarihi olmayan çeyrekler dışarıda. Açıklama tepkisi = −1…+1 gün hisse getirisi eksi aynı grubun eşit ağırlıklı getirisi. Dilimler her çeyrek, her grupta ayrı (10 dilim). 60 gün = +2…+61. gün hisse getirisi eksi grup eşit ağırlıklı getirisi; listeden çıkan hisse son fiyatına kadar sayılır. Kırpılmış = uç %1/%99 değerler sınıra çekilir. t = çeyrek farkları üzerinden Newey-West (1 gecikme). İşlem maliyeti yok.',
 'tables', (select jsonb_agg(j order by k) from (
   select 1 k, j from t1 union all select 2, j from t2
   union all select 10*o + case per when 'ana' then 1 else 2 end, j from t3
   union all select 10*o+3, j from t4) u),
 'chartSets', jsonb_build_array((select j from cs),(select j from cy))) $$;


--
-- Name: pe_q_build(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.pe_q_build() RETURNS integer
    LANGUAGE plpgsql
    SET statement_timeout TO '0'
    AS $$
begin
 drop table if exists pe_q;
 create table pe_q as
 with f as (select distinct on (permaticker, calendardate) permaticker, ticker, calendardate, reportperiod, date fdate, eps, epsdil, netinccmn, sharesbas, shareswa, price
   from sh_fund where permaticker is not null and calendardate >= '2003-03-31' order by permaticker, calendardate, date asc)
 select f.*, (select min(e.date) from sh_ea e where e.permaticker=f.permaticker and e.date > f.reportperiod and e.date <= f.fdate + 5) ea from f;
 insert into runner_settings(key,value) values ('pe_q_done', now()::text) on conflict (key) do update set value=excluded.value;
 return 1;
end $$;


--
-- Name: pe_r5_build(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.pe_r5_build() RETURNS integer
    LANGUAGE plpgsql
    SET statement_timeout TO '0'
    AS $$
begin
 create table if not exists pe_r5 as
 with x as (select e.*,
   e.pp1/nullif(e.pm2,0)-1 - ((select ci from pe_ci c where c.tier=e.tier and c.date=e.dp1)/(select ci from pe_ci c where c.tier=e.tier and c.date=e.dm2)-1) ear,
   e.pp61/nullif(e.pp1,0)-1 - ((select ci from pe_ci c where c.tier=e.tier and c.date=e.dp61)/(select ci from pe_ci c where c.tier=e.tier and c.date=e.dp1)-1) drift,
   e.pp61/nullif(e.pp1,0)-1 raw60,
   e.o0/nullif(e.c_1,0)-1 gap, e.v0/nullif(e.v20,0) rv20,
   date_trunc('quarter', e.d0d)::date qtr, case when e.d0d < '2016-01-01' then 'ana' else 'kontrol' end per
  from pe_ev3b e where e.pm2 > 0 and e.pp1 > 0),
 q as (select tier, percentile_cont(0.01) within group (order by drift) lo, percentile_cont(0.99) within group (order by drift) hi from x where drift is not null group by tier)
 select x.*, least(greatest(x.drift, q.lo), q.hi) dw,
   ntile(10) over (partition by x.tier, x.qtr order by x.ear) dec
 from x join q using (tier) where x.ear is not null and x.drift is not null;
 insert into runner_settings(key,value) values ('pe_ev3_step', 'r5 '||now()) on conflict (key) do update set value=excluded.value;
 return 1;
end $$;


--
-- Name: pe_rve_build(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.pe_rve_build() RETURNS integer
    LANGUAGE plpgsql
    SET statement_timeout TO '0'
    AS $$
declare n int; begin
 insert into pe_set(sname, permaticker, tier, ea, d0d, qtr, per, t0, dp61, v, drift, dw, g, dec)
 select 'rve', x.permaticker, x.tier, x.ea, x.d0d, x.qtr, x.per, x.t0, x.dp61, x.v, x.drift, x.dw, x.g,
   ntile(10) over (partition by x.tier, x.qtr order by x.v)
 from (
  select r.permaticker, r.tier, r.ea, r.d0d, r.qtr, r.per, r.t0, r.dp61, r.drift, r.dw, e.pp61/nullif(e.pp1,0)-1 g,
    e.v0 / nullif(pv.av,0) v
  from pe_r4 r join pe_ev2 e on e.permaticker=r.permaticker and e.ea=r.ea
  cross join lateral (select avg(q.v0) av, count(*) k from (select p.v0 from pe_ev2 p where p.permaticker=r.permaticker and p.d0d < r.d0d and p.v0 > 0 order by p.d0d desc limit 4) q) pv
  where r.tier in ('micro','small') and r.ear > 0 and e.v0 > 0 and pv.k >= 2 and e.pp1 > 0
 ) x where x.v is not null;
 get diagnostics n=row_count;
 perform pe_set_ct_build('rve');
 insert into runner_settings(key,value) values ('pe_rve', n::text||' '||now()) on conflict (key) do update set value=excluded.value;
 return n; end $$;


--
-- Name: pe_rve_buildn(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.pe_rve_buildn() RETURNS integer
    LANGUAGE plpgsql
    SET statement_timeout TO '0'
    AS $$
declare n int; begin
 insert into pe_setn(sname, permaticker, tier, ea, d0d, qtr, per, t0, dp61, v, drift, dw, g, dec)
 select 'rve', x.permaticker, x.tier, x.ea, x.d0d, x.qtr, x.per, x.t0, x.dp61, x.v, x.drift, x.dw, x.g,
   ntile(10) over (partition by x.tier, x.qtr order by x.v)
 from (
  select r.permaticker, r.tier, r.ea, r.d0d, r.qtr, r.per, r.t0, r.dp61, r.drift, r.dw, e.pp61/nullif(e.pp1,0)-1 g,
    e.v0 / nullif(pv.av,0) v
  from pe_r4n r join pe_ev2n e on e.permaticker=r.permaticker and e.ea=r.ea
  cross join lateral (select avg(q.v0) av, count(*) k from (select p.v0 from pe_ev2n p where p.permaticker=r.permaticker and p.d0d < r.d0d and p.v0 > 0 order by p.d0d desc limit 4) q) pv
  where r.tier in ('micro','small') and r.ear > 0 and e.v0 > 0 and pv.k >= 2 and e.pp1 > 0
 ) x where x.v is not null;
 get diagnostics n=row_count;
 perform pe_set_ct_buildn('rve');
 insert into runner_settings(key,value) values ('pe_rve', n::text||' '||now()) on conflict (key) do update set value=excluded.value;
 return n; end $$;


--
-- Name: pe_set_ct_build(text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.pe_set_ct_build(sn text) RETURNS integer
    LANGUAGE plpgsql
    SET statement_timeout TO '0'
    AS $$
begin
 delete from pe_set_ct where sname=sn;
 insert into pe_set_ct
 select sn, h.tier, h.dec, a.arin, s.date, sum(s.dv)/sum(s.vp), count(*)
 from (select e.permaticker, e.tier, e.dec, (e.dw=e.drift) keep, (select date from pe_td where i=e.t0+1) d1, e.dp61 from pe_set e where e.sname=sn and e.dec in (1,10)) h
 cross join lateral (select x.date, (x.closeadj - lag(x.closeadj) over w)/first_value(x.closeadj) over w dv, lag(x.closeadj) over w / first_value(x.closeadj) over w vp
   from sh_sep x where x.permaticker=h.permaticker and x.date between h.d1 and h.dp61 window w as (order by x.date)) s
 cross join (values (false),(true)) a(arin)
 where s.dv is not null and (not a.arin or h.keep)
 group by 1,2,3,4,5;
 insert into runner_settings(key,value) values ('pe_set_ct_'||sn, now()::text) on conflict (key) do update set value=excluded.value;
 return 1;
end $$;


--
-- Name: pe_set_ct_buildn(text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.pe_set_ct_buildn(sn text) RETURNS integer
    LANGUAGE plpgsql
    SET statement_timeout TO '0'
    AS $$
begin
 delete from pe_set_ctn where sname=sn;
 insert into pe_set_ctn
 select sn, h.tier, h.dec, a.arin, s.date, sum(s.dv)/sum(s.vp), count(*)
 from (select e.permaticker, e.tier, e.dec, (e.dw=e.drift) keep, (select date from pe_td where i=e.t0+1) d1, e.dp61 from pe_setn e where e.sname=sn and e.dec in (1,10)) h
 cross join lateral (select x.date, (x.closeadj - lag(x.closeadj) over w)/first_value(x.closeadj) over w dv, lag(x.closeadj) over w / first_value(x.closeadj) over w vp
   from sh_sep x where x.permaticker=h.permaticker and x.date between h.d1 and h.dp61 window w as (order by x.date)) s
 cross join (values (false),(true)) a(arin)
 where s.dv is not null and (not a.arin or h.keep)
 group by 1,2,3,4,5;
 insert into runner_settings(key,value) values ('pe_set_ct_'||sn, now()::text) on conflict (key) do update set value=excluded.value;
 return 1;
end $$;


--
-- Name: pe_set_page(text, text, text, text, text, text, text, jsonb, text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.pe_set_page(sn text, tr text, sl text, sl2 text, vhead text, vcol text, ozet text, yontem jsonb, vfmt text DEFAULT 'p'::text) RETURNS jsonb
    LANGUAGE plpgsql STABLE
    AS $$
declare tip text; lo int; hi int; n10 int; a10 int; n1 int; a1 int; tear jsonb; tbls jsonb; lab text := initcap(tr);
begin
 select round((percentile_cont(0.01) within group (order by drift))::numeric*100), round((percentile_cont(0.99) within group (order by drift))::numeric*100) into lo, hi from pe_r4 where tier=tr;
 select count(*) filter (where dec=10), count(*) filter (where dec=10 and dw<>drift), count(*) filter (where dec=1), count(*) filter (where dec=1 and dw<>drift) into n10, a10, n1, a1 from pe_set where sname=sn and tier=tr;
 tip := 'Her olayın 60 günlük sonucu '||tr||' ortalamasıyla karşılaştırılır. Tüm '||tr||' olayları içinde en üst %1 (ortalamayı +%'||hi||'''den fazla geçen) ve en alt %1 (−%'||abs(lo)||'''den kötü) olaylar çıkarıldı. '||sl||': '||pe_i(a10)||' olay ('||pe_i(n10)||'''de); '||sl2||': '||pe_i(a1)||' olay ('||pe_i(n1)||'''de).';
 with d as (
  select t.date, x.r b,
   coalesce((select r from pe_set_ct c where c.sname=sn and c.tier=tr and c.dec=10 and not c.arin and c.date=t.date),0) s,
   coalesce((select r from pe_set_ct c where c.sname=sn and c.tier=tr and c.dec=1 and not c.arin and c.date=t.date),0) s2,
   coalesce((select r from pe_set_ct c where c.sname=sn and c.tier=tr and c.dec=10 and c.arin and c.date=t.date),0) sx,
   coalesce((select r from pe_set_ct c where c.sname=sn and c.tier=tr and c.dec=1 and c.arin and c.date=t.date),0) s2x
  from pe_td t join pe_idx x on x.tier=tr and x.date=t.date
  where t.date >= (select min(date) from pe_set_ct where sname=sn and tier=tr) and t.date <= (select max(date) from pe_set_ct where sname=sn and tier=tr)),
 dd as (select d.*, case when date<'2016-01-01' then 'ana' else 'kontrol' end per,
   exp(sum(ln(1+s)) over (order by date)) es, exp(sum(ln(1+s2)) over (order by date)) es2, exp(sum(ln(1+b)) over (order by date)) eb,
   exp(sum(ln(1+sx)) over (order by date)) esx, exp(sum(ln(1+s2x)) over (order by date)) es2x from d),
 dm as (select dd.*, es/max(es) over (order by date)-1 dds, eb/max(eb) over (order by date)-1 ddb,
   es/max(es) over (partition by per order by date)-1 pdds, es2/max(es2) over (partition by per order by date)-1 pdds2, eb/max(eb) over (partition by per order by date)-1 pddb from dd),
 m as (select to_char(date,'YYYY-MM') x, (array_agg(es order by date desc))[1] eq, (array_agg(es2 order by date desc))[1] eq2, (array_agg(eb order by date desc))[1] beq,
   (array_agg(esx order by date desc))[1] eqx, (array_agg(es2x order by date desc))[1] eq2x, min(dds) dd, min(ddb) bdd from dm group by 1),
 k as (select per, exp(sum(ln(1+s)))^(252.0/count(*))-1 cs, exp(sum(ln(1+s2)))^(252.0/count(*))-1 cs2, exp(sum(ln(1+b)))^(252.0/count(*))-1 cb,
   avg(s)/nullif(stddev(s),0)*sqrt(252) shs, avg(s2)/nullif(stddev(s2),0)*sqrt(252) shs2, avg(b)/nullif(stddev(b),0)*sqrt(252) shb,
   min(pdds) mds, min(pdds2) mds2, min(pddb) mdb from dm group by per)
 select jsonb_build_object(
  'meta', jsonb_build_object('bh', tr||' ortalaması', 'sl', sl, 'sl2', sl2, 'ctrl', '2016-01', 'xtip', tip,
    'tables', (select jsonb_agg(jsonb_build_object('title', case k.per when 'ana' then '2004–2015 (ana dönem)' else '2016–2026 (kontrol dönemi)' end,
      'rows', jsonb_build_array(
        jsonb_build_array('Yıllık getiri', pe_p(k.cb*100), pe_p(k.cs*100), pe_p(k.cs2*100)),
        jsonb_build_array('Sharpe', replace(replace(to_char(k.shb,'FM90.00'),'.',','),'-','−'), replace(replace(to_char(k.shs,'FM90.00'),'.',','),'-','−'), replace(replace(to_char(k.shs2,'FM90.00'),'.',','),'-','−')),
        jsonb_build_array('Max düşüş', pe_p(k.mdb*100), pe_p(k.mds*100), pe_p(k.mds2*100)))) order by k.per) from k)),
  'series', (select jsonb_build_object('x', jsonb_agg(x order by x), 'eq', jsonb_agg(round(eq::numeric,4) order by x), 'eq2', jsonb_agg(round(eq2::numeric,4) order by x),
    'beq', jsonb_agg(round(beq::numeric,4) order by x), 'eqx', jsonb_agg(round(eqx::numeric,4) order by x), 'eq2x', jsonb_agg(round(eq2x::numeric,4) order by x),
    'dd', jsonb_agg(round(dd::numeric,4) order by x), 'bdd', jsonb_agg(round(bdd::numeric,4) order by x), 'pos', jsonb_agg(0) ) from m))
 into tear;
 with dd as (select dec, percentile_cont(0.5) within group (order by v) vm,
   avg(drift) filter (where per='ana')*100 a, avg(drift) filter (where per='kontrol')*100 k,
   avg((g>0)::int) filter (where per='ana')*100 wa, avg((g>0)::int) filter (where per='kontrol')*100 wk,
   avg(drift) filter (where per='ana' and dw=drift)*100 ax, avg(drift) filter (where per='kontrol' and dw=drift)*100 kx from pe_set where sname=sn and tier=tr group by dec),
 yy as (select extract(year from d0d)::int y, count(*) n, avg((g>0)::int)*100 w, avg((drift>0)::int)*100 o from pe_set where sname=sn and tier=tr and dec=10 group by 1)
 select jsonb_build_array(
  jsonb_build_object('title','Dilimler (en büyükten en küçüğe)',
   'head', jsonb_build_array(jsonb_build_array('',1), jsonb_build_array(vhead,1), jsonb_build_array('Sonraki 60 gün, '||tr||' ortalamasına göre',2), jsonb_build_array('60 günde yükselen (win rate)',2), jsonb_build_array('Uç değerlerden arındırılmış',2,tip)),
   'cols', jsonb_build_array('Dilim',vcol,'2004–2015','2016–2026','2004–2015','2016–2026','2004–2015','2016–2026'),
   'split', 6,
   'rows', (select jsonb_agg(jsonb_build_array(case dec when 1 then '1 (en küçük)' when 10 then '10 (en büyük)' else dec::text end,
      case when vfmt='x' then replace(to_char(round(vm::numeric,2),'FM9990.00'),'.',',')||'x' else pe_p(vm*100) end,
      pe_p(a), pe_p(k), '%'||round(wa)::int, '%'||round(wk)::int, pe_p(ax), pe_p(kx)) order by dec desc) from dd)),
  jsonb_build_object('title', sl||': yıllara göre win rate',
   'cols', jsonb_build_array('Yıl','Olay','60 günde yükselen',lab||' ortalamasını geçen'),
   'rows', (select jsonb_agg(jsonb_build_array(case y when 2004 then '2004 (Eyl–Ara)' when 2026 then '2026 (Oca–Tem)' else y::text end, pe_i(n), '%'||round(w)::int, '%'||round(o)::int) order by y) from yy)))
 into tbls;
 return jsonb_build_object('ozet', ozet, 'tear', tear, 'yontem', yontem, 'tables', tbls);
end $$;


--
-- Name: pe_set_pagen(text, text, text, text, text, text, text, jsonb, text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.pe_set_pagen(sn text, tr text, sl text, sl2 text, vhead text, vcol text, ozet text, yontem jsonb, vfmt text DEFAULT 'p'::text) RETURNS jsonb
    LANGUAGE plpgsql STABLE
    AS $$
declare tip text; lo int; hi int; n10 int; a10 int; n1 int; a1 int; tear jsonb; tbls jsonb; lab text := initcap(tr);
begin
 select round((percentile_cont(0.01) within group (order by drift))::numeric*100), round((percentile_cont(0.99) within group (order by drift))::numeric*100) into lo, hi from pe_r4n where tier=tr;
 select count(*) filter (where dec=10), count(*) filter (where dec=10 and dw<>drift), count(*) filter (where dec=1), count(*) filter (where dec=1 and dw<>drift) into n10, a10, n1, a1 from pe_setn where sname=sn and tier=tr;
 tip := 'Her olayın 60 günlük sonucu '||tr||' ortalamasıyla karşılaştırılır. Tüm '||tr||' olayları içinde en üst %1 (ortalamayı +%'||hi||'''den fazla geçen) ve en alt %1 (−%'||abs(lo)||'''den kötü) olaylar çıkarıldı. '||sl||': '||pe_i(a10)||' olay ('||pe_i(n10)||'''de); '||sl2||': '||pe_i(a1)||' olay ('||pe_i(n1)||'''de).';
 with d as (
  select t.date, x.r b,
   coalesce((select r from pe_set_ctn c where c.sname=sn and c.tier=tr and c.dec=10 and not c.arin and c.date=t.date),0) s,
   coalesce((select r from pe_set_ctn c where c.sname=sn and c.tier=tr and c.dec=1 and not c.arin and c.date=t.date),0) s2,
   coalesce((select r from pe_set_ctn c where c.sname=sn and c.tier=tr and c.dec=10 and c.arin and c.date=t.date),0) sx,
   coalesce((select r from pe_set_ctn c where c.sname=sn and c.tier=tr and c.dec=1 and c.arin and c.date=t.date),0) s2x
  from pe_td t join pe_idx x on x.tier=tr and x.date=t.date
  where t.date >= (select min(date) from pe_set_ctn where sname=sn and tier=tr) and t.date <= (select max(date) from pe_set_ctn where sname=sn and tier=tr)),
 dd as (select d.*, case when date<'2016-01-01' then 'ana' else 'kontrol' end per,
   exp(sum(ln(1+s)) over (order by date)) es, exp(sum(ln(1+s2)) over (order by date)) es2, exp(sum(ln(1+b)) over (order by date)) eb,
   exp(sum(ln(1+sx)) over (order by date)) esx, exp(sum(ln(1+s2x)) over (order by date)) es2x from d),
 dm as (select dd.*, es/max(es) over (order by date)-1 dds, eb/max(eb) over (order by date)-1 ddb,
   es/max(es) over (partition by per order by date)-1 pdds, es2/max(es2) over (partition by per order by date)-1 pdds2, eb/max(eb) over (partition by per order by date)-1 pddb from dd),
 m as (select to_char(date,'YYYY-MM') x, (array_agg(es order by date desc))[1] eq, (array_agg(es2 order by date desc))[1] eq2, (array_agg(eb order by date desc))[1] beq,
   (array_agg(esx order by date desc))[1] eqx, (array_agg(es2x order by date desc))[1] eq2x, min(dds) dd, min(ddb) bdd from dm group by 1),
 k as (select per, exp(sum(ln(1+s)))^(252.0/count(*))-1 cs, exp(sum(ln(1+s2)))^(252.0/count(*))-1 cs2, exp(sum(ln(1+b)))^(252.0/count(*))-1 cb,
   avg(s)/nullif(stddev(s),0)*sqrt(252) shs, avg(s2)/nullif(stddev(s2),0)*sqrt(252) shs2, avg(b)/nullif(stddev(b),0)*sqrt(252) shb,
   min(pdds) mds, min(pdds2) mds2, min(pddb) mdb from dm group by per)
 select jsonb_build_object(
  'meta', jsonb_build_object('bh', tr||' ortalaması', 'sl', sl, 'sl2', sl2, 'ctrl', '2016-01', 'xtip', tip,
    'tables', (select jsonb_agg(jsonb_build_object('title', case k.per when 'ana' then '2004–2015 (ana dönem)' else '2016–2026 (kontrol dönemi)' end,
      'rows', jsonb_build_array(
        jsonb_build_array('Yıllık getiri', pe_p(k.cb*100), pe_p(k.cs*100), pe_p(k.cs2*100)),
        jsonb_build_array('Sharpe', replace(replace(to_char(k.shb,'FM90.00'),'.',','),'-','−'), replace(replace(to_char(k.shs,'FM90.00'),'.',','),'-','−'), replace(replace(to_char(k.shs2,'FM90.00'),'.',','),'-','−')),
        jsonb_build_array('Max düşüş', pe_p(k.mdb*100), pe_p(k.mds*100), pe_p(k.mds2*100)))) order by k.per) from k)),
  'series', (select jsonb_build_object('x', jsonb_agg(x order by x), 'eq', jsonb_agg(round(eq::numeric,4) order by x), 'eq2', jsonb_agg(round(eq2::numeric,4) order by x),
    'beq', jsonb_agg(round(beq::numeric,4) order by x), 'eqx', jsonb_agg(round(eqx::numeric,4) order by x), 'eq2x', jsonb_agg(round(eq2x::numeric,4) order by x),
    'dd', jsonb_agg(round(dd::numeric,4) order by x), 'bdd', jsonb_agg(round(bdd::numeric,4) order by x), 'pos', jsonb_agg(0) ) from m))
 into tear;
 with dd as (select dec, percentile_cont(0.5) within group (order by v) vm,
   avg(drift) filter (where per='ana')*100 a, avg(drift) filter (where per='kontrol')*100 k,
   avg((g>0)::int) filter (where per='ana')*100 wa, avg((g>0)::int) filter (where per='kontrol')*100 wk,
   avg(drift) filter (where per='ana' and dw=drift)*100 ax, avg(drift) filter (where per='kontrol' and dw=drift)*100 kx from pe_setn where sname=sn and tier=tr group by dec),
 yy as (select extract(year from d0d)::int y, count(*) n, avg((g>0)::int)*100 w, avg((drift>0)::int)*100 o from pe_setn where sname=sn and tier=tr and dec=10 group by 1)
 select jsonb_build_array(
  jsonb_build_object('title','Dilimler (en büyükten en küçüğe)',
   'head', jsonb_build_array(jsonb_build_array('',1), jsonb_build_array(vhead,1), jsonb_build_array('Sonraki 60 gün, '||tr||' ortalamasına göre',2), jsonb_build_array('60 günde yükselen (win rate)',2), jsonb_build_array('Uç değerlerden arındırılmış',2,tip)),
   'cols', jsonb_build_array('Dilim',vcol,'2004–2015','2016–2026','2004–2015','2016–2026','2004–2015','2016–2026'),
   'split', 6,
   'rows', (select jsonb_agg(jsonb_build_array(case dec when 1 then '1 (en küçük)' when 10 then '10 (en büyük)' else dec::text end,
      case when vfmt='x' then replace(to_char(round(vm::numeric,2),'FM9990.00'),'.',',')||'x' else pe_p(vm*100) end,
      pe_p(a), pe_p(k), '%'||round(wa)::int, '%'||round(wk)::int, pe_p(ax), pe_p(kx)) order by dec desc) from dd)),
  jsonb_build_object('title', sl||': yıllara göre win rate',
   'cols', jsonb_build_array('Yıl','Olay','60 günde yükselen',lab||' ortalamasını geçen'),
   'rows', (select jsonb_agg(jsonb_build_array(case y when 2004 then '2004 (Eyl–Ara)' when 2026 then '2026 (Oca–Tem)' else y::text end, pe_i(n), '%'||round(w)::int, '%'||round(o)::int) order by y) from yy)))
 into tbls;
 return jsonb_build_object('ozet', ozet, 'tear', tear, 'yontem', yontem, 'tables', tbls);
end $$;


--
-- Name: pe_small_pages(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.pe_small_pages() RETURNS integer
    LANGUAGE plpgsql
    AS $$
declare y jsonb;
begin
 select replace(replace(replace((result_table->'yontem')::text,'micro','small'),'Micro','Small'),'micro grubu','small grubu')::jsonb into y from strategies where id=144;
 insert into pe_pg_small(sn,j) values ('gap', pe_set_page('gap','small','En büyük gap %10','En küçük gap %10','Açılış gap''i','0. gün açılışı / önceki kapanış',
  'Bilanço günü yukarı gap''le açan small hisseleri gap büyüklüğüne göre sıralıyoruz. En büyük ve en küçük %10''u 60 gün tutup small ortalamasıyla karşılaştırıyoruz.', y, 'p'))
  on conflict (sn) do update set j=excluded.j, at=now();
 select replace(replace((result_table->'yontem')::text,'micro','small'),'Micro','Small')::jsonb into y from strategies where id=145;
 insert into pe_pg_small(sn,j) values ('rv20', pe_set_page('rv20','small','En yüksek RVOL %10','En düşük RVOL %10','RVOL','0. gün hacmi / son 20 gün ortalaması',
  'Bilançoya pozitif tepki veren small hisseleri bilanço günü hacmine (RVOL) göre sıralıyoruz. En yüksek ve en düşük %10''u 60 gün tutup small ortalamasıyla karşılaştırıyoruz.', y, 'x'))
  on conflict (sn) do update set j=excluded.j, at=now();
 insert into runner_settings(key,value) values ('pe_small_pages','ok '||now()) on conflict (key) do update set value=excluded.value;
 return 2; end $$;


--
-- Name: pe_sn_retry(integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.pe_sn_retry(n integer) RETURNS integer
    LANGUAGE plpgsql
    AS $$
declare k int;
begin
  insert into pe_sn_ok2 select c.permaticker, c.t0, h.content::jsonb from pe_sn_chk2 c join net._http_response h on h.id=c.rid and h.created >= c.at - interval '2 minutes'
   where left(h.content,1)='{' and not exists (select 1 from pe_sn_ok2 o where o.permaticker=c.permaticker and o.t0=c.t0);
  update pe_sn_chk2 c set at=now(), rid=net.http_get('https://stocknewsapi.com/api/v1?tickers='||c.ticker||'&items=50&date='||to_char(c.new_d0-1,'MMDDYYYY')||'-'||to_char(c.d8k,'MMDDYYYY')||'&token='||(select value from runner_settings where key='stocknews_api_key'), timeout_milliseconds:=30000)
   where (c.permaticker, c.t0) in (select permaticker, t0 from pe_sn_chk2 x where not exists (select 1 from pe_sn_ok2 o where o.permaticker=x.permaticker and o.t0=x.t0) limit n);
  get diagnostics k = row_count; return k;
end $$;


--
-- Name: pe_sn_retry3(integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.pe_sn_retry3(n integer) RETURNS integer
    LANGUAGE plpgsql
    AS $$
declare k int;
begin
  insert into pe_sn_ok3 select c.permaticker, c.t0, h.content::jsonb from pe_sn_chk3 c join net._http_response h on h.id=c.rid and h.created >= c.at - interval '2 minutes'
   where left(h.content,1)='{' and not exists (select 1 from pe_sn_ok3 o where o.permaticker=c.permaticker and o.t0=c.t0);
  update pe_sn_chk3 c set at=now(), rid=net.http_get('https://stocknewsapi.com/api/v1?tickers='||c.ticker||'&items=50&date='||to_char(c.new_d0-1,'MMDDYYYY')||'-'||to_char(c.d8k,'MMDDYYYY')||'&token='||(select value from runner_settings where key='stocknews_api_key'), timeout_milliseconds:=30000)
   where (c.permaticker, c.t0) in (select permaticker, t0 from pe_sn_chk3 x where (x.at is null or x.at < now()-interval '25 seconds') and not exists (select 1 from pe_sn_ok3 o where o.permaticker=x.permaticker and o.t0=x.t0) limit n);
  get diagnostics k = row_count;
  update runner_settings set value=(value::int+k)::text where key='snapi_calls_tradelab';
  return k;
end $$;


--
-- Name: pe_sub_tick(integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.pe_sub_tick(n integer DEFAULT 6) RETURNS integer
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    SET statement_timeout TO '0'
    AS $$
declare k int; ua text;
begin
  select value into ua from runner_settings where key='sec_ua';
  create temp table if not exists _r on commit drop as select q.cik, q.fname, r.status_code sc, r.content c from pe_sub_q q join net._http_response r on r.id=q.rid with no data;
  insert into _r select q.cik, q.fname, r.status_code, r.content from pe_sub_q q join net._http_response r on r.id=q.rid where not q.done;
  insert into pe_8k(cik, acc, filing_date, accept_raw, items)
  select x.cik, j->'accessionNumber'->>(i::int-1), (j->'filingDate'->>(i::int-1))::date, j->'acceptanceDateTime'->>(i::int-1), j->'items'->>(i::int-1)
  from (select cik, case when fname like '%submissions%' then c::jsonb else c::jsonb->'filings'->'recent' end j from _r where sc=200 and left(c,1)='{') x
  cross join lateral jsonb_array_elements_text(j->'form') with ordinality t(f,i)
  where f='8-K' and coalesce(j->'items'->>(i::int-1),'') like '%2.02%' on conflict do nothing;
  insert into pe_sub_q(cik, fname)
  select x.cik, fl->>'name' from (select cik, c::jsonb->'filings'->'files' fs from _r where sc=200 and left(c,1)='{' and fname not like '%submissions%') x
  cross join lateral jsonb_array_elements(coalesce(fs,'[]'::jsonb)) fl where (fl->>'filingTo')::date >= '2004-08-01' on conflict do nothing;
  update pe_sub_q q set done=true, sc=r.sc from _r r where r.cik=q.cik and r.fname=q.fname and r.sc in (200,404);
  update pe_sub_q q set rid=null, tries=q.tries+1, sc=r.sc from _r r where r.cik=q.cik and r.fname=q.fname and r.sc not in (200,404);
  update pe_sub_q set done=true where tries>=5 and not done;
  update pe_sub_q set rid=null, tries=tries+1 where not done and rid is not null and rid < (select coalesce(max(id),0)-300 from net._http_response) and not exists (select 1 from net._http_response r where r.id=pe_sub_q.rid);
  update pe_sub_q q set rid = net.http_get('https://data.sec.gov/submissions/'||q.fname, headers:=jsonb_build_object('User-Agent',ua), timeout_milliseconds:=30000)
  where (q.cik, q.fname) in (select cik, fname from pe_sub_q where not done and rid is null order by cik, fname limit n);
  get diagnostics k = row_count;
  if k=0 and not exists (select 1 from pe_sub_q where not done) then
    perform cron.unschedule('pe-sub');
    insert into runner_settings(key,value) values ('pe_sub_done', now()::text) on conflict (key) do update set value=excluded.value;
  end if;
  return k;
end $$;


--
-- Name: pe_sub_tick2(integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.pe_sub_tick2(n integer DEFAULT 30) RETURNS integer
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    SET statement_timeout TO '0'
    AS $$
declare k int; ua text;
begin
  select value into ua from runner_settings where key='sec_ua';
  create temp table if not exists _r2 on commit drop as select q.cik, q.fname, r.status_code sc, r.content c from pe_sub_q2 q join net._http_response r on r.id=q.rid with no data;
  insert into _r2 select q.cik, q.fname, r.status_code, r.content from pe_sub_q2 q join net._http_response r on r.id=q.rid where not q.done;
  insert into pe_8k2(cik, acc, form, filing_date, accept_raw, items)
  select x.cik, a.v, f.v, d.v::date, t.v, it.v
  from (select cik, case when fname like '%submissions%' then c::jsonb else c::jsonb->'filings'->'recent' end j from _r2 where sc=200 and left(c,1)='{') x
  cross join lateral jsonb_array_elements_text(x.j->'form') with ordinality f(v,i)
  join lateral jsonb_array_elements_text(x.j->'items') with ordinality it(v,i) on it.i=f.i
  join lateral jsonb_array_elements_text(x.j->'accessionNumber') with ordinality a(v,i) on a.i=f.i
  join lateral jsonb_array_elements_text(x.j->'filingDate') with ordinality d(v,i) on d.i=f.i
  join lateral jsonb_array_elements_text(x.j->'acceptanceDateTime') with ordinality t(v,i) on t.i=f.i
  where f.v in ('8-K','8-K/A') and it.v like '%2.02%' on conflict do nothing;
  update pe_sub_q2 q set done=true, sc=r.sc from _r2 r where r.cik=q.cik and r.fname=q.fname and r.sc in (200,404);
  update pe_sub_q2 q set rid=null, tries=q.tries+1, sc=r.sc from _r2 r where r.cik=q.cik and r.fname=q.fname and r.sc not in (200,404);
  update pe_sub_q2 set done=true where tries>=5 and not done;
  update pe_sub_q2 set rid=null, tries=tries+1 where not done and rid is not null and rid < (select coalesce(max(id),0)-500 from net._http_response) and not exists (select 1 from net._http_response r where r.id=pe_sub_q2.rid);
  update pe_sub_q2 q set rid = net.http_get('https://data.sec.gov/submissions/'||q.fname, headers:=jsonb_build_object('User-Agent',ua), timeout_milliseconds:=30000)
  where (q.cik, q.fname) in (select cik, fname from pe_sub_q2 where not done and rid is null order by cik, fname limit n);
  get diagnostics k = row_count;
  if k=0 and not exists (select 1 from pe_sub_q2 where not done) then
    perform cron.unschedule('pe-sub2');
    insert into runner_settings(key,value) values ('pe_sub2_done', now()::text) on conflict (key) do update set value=excluded.value;
  end if;
  return k;
end $$;


--
-- Name: pe_sue_build(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.pe_sue_build() RETURNS integer
    LANGUAGE plpgsql
    SET statement_timeout TO '0'
    AS $$
begin
 drop table if exists pe_sue;
 create table pe_sue as
 with q as (select permaticker, ticker, calendardate, reportperiod, fdate, ea, eps from pe_q where eps is not null),
 d as (select a.*, b.eps eps4, a.eps - b.eps de from q a left join q b on b.permaticker=a.permaticker and b.calendardate=(a.calendardate - interval '1 year')::date),
 w as (select d.*, stddev_samp(de) over w8 sd, count(de) over w8 nsd from d window w8 as (partition by permaticker order by calendardate rows between 8 preceding and 1 preceding))
 select * from w where ea is not null and calendardate >= '2004-06-30';
 insert into runner_settings(key,value) values ('pe_sue_done', now()::text) on conflict (key) do update set value=excluded.value;
 return 1;
end $$;


--
-- Name: pe_tear(text, integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.pe_tear(tr text, dk integer) RETURNS jsonb
    LANGUAGE sql STABLE
    AS $$
with d as (
 select t.date, coalesce(c.r,0) s, coalesce(c.n,0) n, x.r b
 from pe_td t join pe_idx x on x.tier=tr and x.date=t.date
 left join pe_ctd2 c on c.tier=tr and c.dec=dk and c.date=t.date
 where t.date >= (select min(date) from pe_ctd2 where tier=tr and dec=dk) and t.date <= (select max(date) from pe_ctd2 where tier=tr and dec=dk)),
dd as (select d.*, case when date<'2016-01-01' then 'ana' else 'kontrol' end per,
  exp(sum(ln(1+s)) over (order by date)) es, exp(sum(ln(1+b)) over (order by date)) eb from d),
dm as (select dd.*, es/max(es) over (order by date)-1 dds, eb/max(eb) over (order by date)-1 ddb,
  es/max(es) over (partition by per order by date)-1 pdds, eb/max(eb) over (partition by per order by date)-1 pddb from dd),
m as (select to_char(date,'YYYY-MM') x, (array_agg(es order by date desc))[1] eq, (array_agg(eb order by date desc))[1] beq,
  min(dds) dd, min(ddb) bdd, avg(n) pos from dm group by 1),
k as (select per, count(*) nd, exp(sum(ln(1+s)))^(252.0/count(*))-1 cs, exp(sum(ln(1+b)))^(252.0/count(*))-1 cb,
  avg(s)/nullif(stddev(s),0)*sqrt(252) shs, avg(b)/nullif(stddev(b),0)*sqrt(252) shb, min(pdds) mds, min(pddb) mdb from dm group by per),
ne as (select per, count(*) n from pe_r4 where tier=tr and dec=dk group by per),
tb as (select jsonb_agg(jsonb_build_object('title', case k.per when 'ana' then '2004–2015 (ana dönem)' else '2016–2026 (kontrol dönemi)' end,
  'rows', jsonb_build_array(
    jsonb_build_array('Yıllık getiri', pe_p(k.cb*100), pe_p(k.cs*100)),
    jsonb_build_array('Sharpe', replace(to_char(k.shb,'FM90.00'),'.',','), replace(to_char(k.shs,'FM90.00'),'.',',')),
    jsonb_build_array('Max düşüş', pe_p(k.mdb*100), pe_p(k.mds*100)),
    jsonb_build_array('Olay sayısı', '—', pe_i(ne.n)))) order by k.per) j from k join ne using (per))
select jsonb_build_object(
 'meta', jsonb_build_object('bh', tr||' eşit ağırlıklı', 'sl', case dk when 10 then 'En iyi tepki %10' when 1 then 'En kötü tepki %10' end, 'ctrl', '2016-01', 'tables', (select j from tb)),
 'series', (select jsonb_build_object('x', jsonb_agg(x order by x), 'eq', jsonb_agg(round(eq::numeric,4) order by x), 'beq', jsonb_agg(round(beq::numeric,4) order by x),
   'dd', jsonb_agg(round(dd::numeric,4) order by x), 'bdd', jsonb_agg(round(bdd::numeric,4) order by x), 'pos', jsonb_agg(round(pos::numeric,1) order by x)) from m)) $$;


--
-- Name: pe_tear3(text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.pe_tear3(tr text) RETURNS jsonb
    LANGUAGE sql STABLE
    AS $$
with d as (
 select t.date, coalesce(c.r,0) s, coalesce(c2.r,0) s2, coalesce(c.n,0) n, x.r b
 from pe_td t join pe_idx x on x.tier=tr and x.date=t.date
 left join pe_ctd2 c on c.tier=tr and c.dec=10 and c.date=t.date
 left join pe_ctd2 c2 on c2.tier=tr and c2.dec=1 and c2.date=t.date
 where t.date >= (select min(date) from pe_ctd2 where tier=tr) and t.date <= (select max(date) from pe_ctd2 where tier=tr)),
dd as (select d.*, case when date<'2016-01-01' then 'ana' else 'kontrol' end per,
  exp(sum(ln(1+s)) over (order by date)) es, exp(sum(ln(1+s2)) over (order by date)) es2, exp(sum(ln(1+b)) over (order by date)) eb from d),
dm as (select dd.*, es/max(es) over (order by date)-1 dds, eb/max(eb) over (order by date)-1 ddb,
  es/max(es) over (partition by per order by date)-1 pdds, es2/max(es2) over (partition by per order by date)-1 pdds2, eb/max(eb) over (partition by per order by date)-1 pddb from dd),
m as (select to_char(date,'YYYY-MM') x, (array_agg(es order by date desc))[1] eq, (array_agg(es2 order by date desc))[1] eq2, (array_agg(eb order by date desc))[1] beq,
  min(dds) dd, min(ddb) bdd, avg(n) pos from dm group by 1),
k as (select per, exp(sum(ln(1+s)))^(252.0/count(*))-1 cs, exp(sum(ln(1+s2)))^(252.0/count(*))-1 cs2, exp(sum(ln(1+b)))^(252.0/count(*))-1 cb,
  avg(s)/nullif(stddev(s),0)*sqrt(252) shs, avg(s2)/nullif(stddev(s2),0)*sqrt(252) shs2, avg(b)/nullif(stddev(b),0)*sqrt(252) shb,
  min(pdds) mds, min(pdds2) mds2, min(pddb) mdb from dm group by per),
f2 as (select x, replace(to_char(v,'FM90.00'),'.',',') s from (values (1)) z(x) cross join lateral (select 0::numeric v) q),
tb as (select jsonb_agg(jsonb_build_object('title', case k.per when 'ana' then '2004–2015 (ana dönem)' else '2016–2026 (kontrol dönemi)' end,
  'rows', jsonb_build_array(
    jsonb_build_array('Yıllık getiri', pe_p(k.cb*100), pe_p(k.cs*100), pe_p(k.cs2*100)),
    jsonb_build_array('Sharpe', replace(replace(to_char(k.shb,'FM90.00'),'.',','),'-','−'), replace(replace(to_char(k.shs,'FM90.00'),'.',','),'-','−'), replace(replace(to_char(k.shs2,'FM90.00'),'.',','),'-','−')),
    jsonb_build_array('Max düşüş', pe_p(k.mdb*100), pe_p(k.mds*100), pe_p(k.mds2*100)))) order by k.per) j from k)
select jsonb_build_object(
 'meta', jsonb_build_object('bh', tr||' ortalaması', 'sl', 'En iyi tepki %10', 'sl2', 'En kötü tepki %10', 'ctrl', '2016-01', 'tables', (select j from tb)),
 'series', (select jsonb_build_object('x', jsonb_agg(x order by x), 'eq', jsonb_agg(round(eq::numeric,4) order by x), 'eq2', jsonb_agg(round(eq2::numeric,4) order by x), 'beq', jsonb_agg(round(beq::numeric,4) order by x),
   'dd', jsonb_agg(round(dd::numeric,4) order by x), 'bdd', jsonb_agg(round(bdd::numeric,4) order by x), 'pos', jsonb_agg(round(pos::numeric,1) order by x)) from m)) $$;


--
-- Name: pe_tear3n(text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.pe_tear3n(tr text) RETURNS jsonb
    LANGUAGE sql STABLE
    AS $$
with d as (
 select t.date, coalesce(c.r,0) s, coalesce(c2.r,0) s2, coalesce(c.n,0) n, x.r b
 from pe_td t join pe_idx x on x.tier=tr and x.date=t.date
 left join pe_ctd2n c on c.tier=tr and c.dec=10 and c.date=t.date
 left join pe_ctd2n c2 on c2.tier=tr and c2.dec=1 and c2.date=t.date
 where t.date >= (select min(date) from pe_ctd2n where tier=tr) and t.date <= (select max(date) from pe_ctd2n where tier=tr)),
dd as (select d.*, case when date<'2016-01-01' then 'ana' else 'kontrol' end per,
  exp(sum(ln(1+s)) over (order by date)) es, exp(sum(ln(1+s2)) over (order by date)) es2, exp(sum(ln(1+b)) over (order by date)) eb from d),
dm as (select dd.*, es/max(es) over (order by date)-1 dds, eb/max(eb) over (order by date)-1 ddb,
  es/max(es) over (partition by per order by date)-1 pdds, es2/max(es2) over (partition by per order by date)-1 pdds2, eb/max(eb) over (partition by per order by date)-1 pddb from dd),
m as (select to_char(date,'YYYY-MM') x, (array_agg(es order by date desc))[1] eq, (array_agg(es2 order by date desc))[1] eq2, (array_agg(eb order by date desc))[1] beq,
  min(dds) dd, min(ddb) bdd, avg(n) pos from dm group by 1),
k as (select per, exp(sum(ln(1+s)))^(252.0/count(*))-1 cs, exp(sum(ln(1+s2)))^(252.0/count(*))-1 cs2, exp(sum(ln(1+b)))^(252.0/count(*))-1 cb,
  avg(s)/nullif(stddev(s),0)*sqrt(252) shs, avg(s2)/nullif(stddev(s2),0)*sqrt(252) shs2, avg(b)/nullif(stddev(b),0)*sqrt(252) shb,
  min(pdds) mds, min(pdds2) mds2, min(pddb) mdb from dm group by per),
f2 as (select x, replace(to_char(v,'FM90.00'),'.',',') s from (values (1)) z(x) cross join lateral (select 0::numeric v) q),
tb as (select jsonb_agg(jsonb_build_object('title', case k.per when 'ana' then '2004–2015 (ana dönem)' else '2016–2026 (kontrol dönemi)' end,
  'rows', jsonb_build_array(
    jsonb_build_array('Yıllık getiri', pe_p(k.cb*100), pe_p(k.cs*100), pe_p(k.cs2*100)),
    jsonb_build_array('Sharpe', replace(replace(to_char(k.shb,'FM90.00'),'.',','),'-','−'), replace(replace(to_char(k.shs,'FM90.00'),'.',','),'-','−'), replace(replace(to_char(k.shs2,'FM90.00'),'.',','),'-','−')),
    jsonb_build_array('Max düşüş', pe_p(k.mdb*100), pe_p(k.mds*100), pe_p(k.mds2*100)))) order by k.per) j from k)
select jsonb_build_object(
 'meta', jsonb_build_object('bh', tr||' ortalaması', 'sl', 'En iyi tepki %10', 'sl2', 'En kötü tepki %10', 'ctrl', '2016-01', 'tables', (select j from tb)),
 'series', (select jsonb_build_object('x', jsonb_agg(x order by x), 'eq', jsonb_agg(round(eq::numeric,4) order by x), 'eq2', jsonb_agg(round(eq2::numeric,4) order by x), 'beq', jsonb_agg(round(beq::numeric,4) order by x),
   'dd', jsonb_agg(round(dd::numeric,4) order by x), 'bdd', jsonb_agg(round(bdd::numeric,4) order by x), 'pos', jsonb_agg(round(pos::numeric,1) order by x)) from m)) $$;


--
-- Name: pe_tearn(text, integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.pe_tearn(tr text, dk integer) RETURNS jsonb
    LANGUAGE sql STABLE
    AS $$
with d as (
 select t.date, coalesce(c.r,0) s, coalesce(c.n,0) n, x.r b
 from pe_td t join pe_idx x on x.tier=tr and x.date=t.date
 left join pe_ctd2n c on c.tier=tr and c.dec=dk and c.date=t.date
 where t.date >= (select min(date) from pe_ctd2n where tier=tr and dec=dk) and t.date <= (select max(date) from pe_ctd2n where tier=tr and dec=dk)),
dd as (select d.*, case when date<'2016-01-01' then 'ana' else 'kontrol' end per,
  exp(sum(ln(1+s)) over (order by date)) es, exp(sum(ln(1+b)) over (order by date)) eb from d),
dm as (select dd.*, es/max(es) over (order by date)-1 dds, eb/max(eb) over (order by date)-1 ddb,
  es/max(es) over (partition by per order by date)-1 pdds, eb/max(eb) over (partition by per order by date)-1 pddb from dd),
m as (select to_char(date,'YYYY-MM') x, (array_agg(es order by date desc))[1] eq, (array_agg(eb order by date desc))[1] beq,
  min(dds) dd, min(ddb) bdd, avg(n) pos from dm group by 1),
k as (select per, count(*) nd, exp(sum(ln(1+s)))^(252.0/count(*))-1 cs, exp(sum(ln(1+b)))^(252.0/count(*))-1 cb,
  avg(s)/nullif(stddev(s),0)*sqrt(252) shs, avg(b)/nullif(stddev(b),0)*sqrt(252) shb, min(pdds) mds, min(pddb) mdb from dm group by per),
ne as (select per, count(*) n from pe_r4n where tier=tr and dec=dk group by per),
tb as (select jsonb_agg(jsonb_build_object('title', case k.per when 'ana' then '2004–2015 (ana dönem)' else '2016–2026 (kontrol dönemi)' end,
  'rows', jsonb_build_array(
    jsonb_build_array('Yıllık getiri', pe_p(k.cb*100), pe_p(k.cs*100)),
    jsonb_build_array('Sharpe', replace(to_char(k.shb,'FM90.00'),'.',','), replace(to_char(k.shs,'FM90.00'),'.',',')),
    jsonb_build_array('Max düşüş', pe_p(k.mdb*100), pe_p(k.mds*100)),
    jsonb_build_array('Olay sayısı', '—', pe_i(ne.n)))) order by k.per) j from k join ne using (per))
select jsonb_build_object(
 'meta', jsonb_build_object('bh', tr||' eşit ağırlıklı', 'sl', case dk when 10 then 'En iyi tepki %10' when 1 then 'En kötü tepki %10' end, 'ctrl', '2016-01', 'tables', (select j from tb)),
 'series', (select jsonb_build_object('x', jsonb_agg(x order by x), 'eq', jsonb_agg(round(eq::numeric,4) order by x), 'beq', jsonb_agg(round(beq::numeric,4) order by x),
   'dd', jsonb_agg(round(dd::numeric,4) order by x), 'bdd', jsonb_agg(round(bdd::numeric,4) order by x), 'pos', jsonb_agg(round(pos::numeric,1) order by x)) from m)) $$;


--
-- Name: pe_vfmt(double precision, text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.pe_vfmt(v double precision, k text) RETURNS text
    LANGUAGE sql IMMUTABLE
    AS $$
 select case when k='x' then replace(to_char(round(v::numeric,2),'FM9990.00'),'.',',')||'x' else pe_p(v*100) end $$;


--
-- Name: pe_y_fix(jsonb); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.pe_y_fix(y jsonb) RETURNS jsonb
    LANGUAGE sql IMMUTABLE
    AS $$
 select replace(replace(replace(replace(y::text,
  'Çeyrek bilanço açıklaması (SEC 8-K, madde 2.02).', 'Her takvim çeyreğinde ilk kazanç açıklaması (SEC 8-K veya 8-K/A, madde 2.02; ön sonuç açıklandıysa o).'),
  ' 8-K bulunmayan çeyrekler dışarıda.', ' SEC kaydı olmayan çeyreklerde Sharadar tarihi.'),
  ' Saati olmayan %2 olayda iki günden adet hacmi yüksek olan.', ''),
  'Eki 2026', 'Tem 2026')::jsonb $$;


--
-- Name: pead_a(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.pead_a() RETURNS void
    LANGUAGE plpgsql
    SET statement_timeout TO '0'
    AS $$
begin
 update pead_ev p set eps_actual=coalesce(p.eps_actual,a.eps_actual), eps_estimate=coalesce(p.eps_estimate,a.eps_estimate)
 from av_eps a where a.symbol_id=p.symbol_id and abs(a.report_date-p.report_date)<=3 and (p.eps_actual is null or p.eps_estimate is null);
 update pead_ev p set base = case when a.report_time='post-market' then p.report_date+1 else p.report_date end, src='av'
 from av_eps a where p.src='tarih' and a.symbol_id=p.symbol_id and a.report_date=p.report_date and a.report_time in ('pre-market','post-market');
 insert into pead_ev(year,tier,symbol_id,cik,period,report_date,timing,eps_actual,eps_estimate,base,src)
 select u.year,u.tier,u.symbol_id,u.cik,a.period,a.report_date,a.report_time,a.eps_actual,a.eps_estimate,
   case when a.report_time='post-market' then a.report_date+1 else a.report_date end, case when a.report_time in ('pre-market','post-market') then 'av' else 'tarih' end
 from universe_ms2 u join av_eps a on a.symbol_id=u.symbol_id
   and a.report_date between make_date(u.year,7,1) and least(coalesce(u.cikis,'9999-01-01'::date), make_date(u.year+1,6,30))
 where u.symbol_id in (select symbol_id from av_eps_q where grp='bos')
   and not exists (select 1 from ms_exclude_y e where e.year=u.year and e.symbol_id=u.symbol_id)
   and not exists (select 1 from pead_ev p where p.symbol_id=a.symbol_id and p.period=a.period);
 create table pead_px2 as
 select p.id, p.tier, p.base, x.ds, x.px, x.raw
 from pead_ev p cross join lateral (
   select array_agg(d.date order by d.date) ds, array_agg(d.adj_close order by d.date) px, array_agg(d.close order by d.date) raw
   from daily_bars d where d.symbol_id=p.symbol_id and d.date between p.base-10 and p.base+100 and d.adj_close>0) x;
 create table pead_bidx as select tier, date, exp(sum(ln(1+r)) over (partition by tier order by date)) idx from pead_bench;
 create unique index on pead_bidx(tier,date);
 create table pead_car(id bigint primary key, tier text, d0 date, eps_actual float8, eps_estimate float8, p_1 float8, src text, ear float8, car float8[]);
 insert into runner_settings(key,value,updated_at) values('pead_a_done',now()::text,now()) on conflict (key) do update set value=excluded.value, updated_at=now();
end $$;


--
-- Name: pead_all(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.pead_all() RETURNS void
    LANGUAGE plpgsql
    SET statement_timeout TO '0'
    AS $$
begin
 -- 1) eksik EPS / beklenti
 update pead_ev p set eps_actual=coalesce(p.eps_actual,a.eps_actual), eps_estimate=coalesce(p.eps_estimate,a.eps_estimate)
 from av_eps a where a.symbol_id=p.symbol_id and abs(a.report_date-p.report_date)<=3 and (p.eps_actual is null or p.eps_estimate is null);
 -- 2) saat eksikse AV'den
 update pead_ev p set base = case when a.report_time='post-market' then p.report_date+1 else p.report_date end, src='av'
 from av_eps a where p.src='tarih' and a.symbol_id=p.symbol_id and a.report_date=p.report_date and a.report_time in ('pre-market','post-market');
 -- 3) EODHD'de hiç olmayan hisseler için AV olayları
 insert into pead_ev(year,tier,symbol_id,cik,period,report_date,timing,eps_actual,eps_estimate,base,src)
 select u.year,u.tier,u.symbol_id,u.cik,a.period,a.report_date,a.report_time,a.eps_actual,a.eps_estimate,
   case when a.report_time='post-market' then a.report_date+1 else a.report_date end, case when a.report_time in ('pre-market','post-market') then 'av' else 'tarih' end
 from universe_ms2 u join av_eps a on a.symbol_id=u.symbol_id
   and a.report_date between make_date(u.year,7,1) and least(coalesce(u.cikis,'9999-01-01'::date), make_date(u.year+1,6,30))
 where u.symbol_id in (select symbol_id from av_eps_q where grp='bos')
   and not exists (select 1 from ms_exclude_y e where e.year=u.year and e.symbol_id=u.symbol_id)
   and not exists (select 1 from pead_ev p where p.symbol_id=a.symbol_id and p.period=a.period);
 -- 4) fiyat pencereleri
 create table pead_px2 as
 select p.id, p.tier, p.base, x.ds, x.px, x.raw
 from pead_ev p cross join lateral (
   select array_agg(d.date order by d.date) ds, array_agg(d.adj_close order by d.date) px, array_agg(d.close order by d.date) raw
   from daily_bars d where d.symbol_id=p.symbol_id and d.date between p.base-10 and p.base+100 and d.adj_close>0) x;
 -- 5) grup endeksi
 create table pead_bidx as select tier, date, exp(sum(ln(1+r)) over (partition by tier order by date)) idx from pead_bench;
 create index on pead_bidx(tier,date);
 -- 6) olay başına tepki + 60 günlük kayma
 create table pead_car as
 with e as (
   select x.*, (select min(i) from generate_subscripts(x.ds,1) i where x.ds[i]>=x.base) i0 from pead_px2 x where x.ds is not null),
 e2 as (select e.*, p.eps_actual, p.eps_estimate, p.src from e join pead_ev p on p.id=e.id where e.i0>=3 and e.i0+1<=array_length(e.ds,1)),
 k as (
   select e2.id, e2.tier, e2.ds[e2.i0] d0, e2.eps_actual, e2.eps_estimate, e2.raw[e2.i0-1] p_1, e2.src,
     e2.px[e2.i0+1]/e2.px[e2.i0-2]-1 - (b1.idx/bm2.idx-1) ear,
     g.k, e2.px[e2.i0+1+g.k]/e2.px[e2.i0+1]-1 - (bk.idx/b1.idx-1) car
   from e2
   join pead_bidx bm2 on bm2.tier=e2.tier and bm2.date=e2.ds[e2.i0-2]
   join pead_bidx b1 on b1.tier=e2.tier and b1.date=e2.ds[e2.i0+1]
   cross join lateral generate_series(1, least(59, array_length(e2.ds,1)-e2.i0-1)) g(k)
   join pead_bidx bk on bk.tier=e2.tier and bk.date=e2.ds[e2.i0+1+g.k])
 select id, tier, d0, eps_actual, eps_estimate, p_1, src, ear, array_agg(car order by k) car from k group by 1,2,3,4,5,6,7,8;
 insert into runner_settings(key,value,updated_at) values('pead_all_done',now()::text,now()) on conflict (key) do update set value=excluded.value, updated_at=now();
 perform cron.unschedule('av-eps');
end $$;


--
-- Name: pead_b_tick(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.pead_b_tick() RETURNS text
    LANGUAGE plpgsql
    SET statement_timeout TO '0'
    AS $$
declare c record;
begin
 select * into c from pead_bq where not done order by tier,y limit 1;
 if not found then return 'bitti'; end if;
 insert into pead_car
 with e as (
   select x.*, (select min(i) from generate_subscripts(x.ds,1) i where x.ds[i]>=x.base) i0
   from pead_px2 x join pead_ev p on p.id=x.id where x.tier=c.tier and p.year=c.y and x.ds is not null),
 e2 as (select e.*, p.eps_actual, p.eps_estimate, p.src from e join pead_ev p on p.id=e.id where e.i0>=3 and e.i0+1<=array_length(e.ds,1)),
 k as (
   select e2.id, e2.tier, e2.ds[e2.i0] d0, e2.eps_actual, e2.eps_estimate, e2.raw[e2.i0-1] p_1, e2.src,
     e2.px[e2.i0+1]/e2.px[e2.i0-2]-1 - (b1.idx/bm2.idx-1) ear,
     g.k, e2.px[e2.i0+1+g.k]/e2.px[e2.i0+1]-1 - (bk.idx/b1.idx-1) car
   from e2
   join pead_bidx bm2 on bm2.tier=e2.tier and bm2.date=e2.ds[e2.i0-2]
   join pead_bidx b1 on b1.tier=e2.tier and b1.date=e2.ds[e2.i0+1]
   cross join lateral generate_series(1, least(59, array_length(e2.ds,1)-e2.i0-1)) g(k)
   join pead_bidx bk on bk.tier=e2.tier and bk.date=e2.ds[e2.i0+1+g.k])
 select id, tier, d0, eps_actual, eps_estimate, p_1, src, ear, array_agg(car order by k) from k group by 1,2,3,4,5,6,7,8
 on conflict (id) do nothing;
 update pead_bq set done=true where tier=c.tier and y=c.y;
 return c.tier||' '||c.y;
end $$;


--
-- Name: pead_build(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.pead_build() RETURNS void
    LANGUAGE plpgsql
    SET statement_timeout TO '0'
    AS $$
begin
 drop table if exists pead_bench;
 create table pead_bench as
 with u as (select year,tier,symbol_id, make_date(year,7,1) d0, least(coalesce(cikis,'9999-01-01'::date), make_date(year+1,6,30)) d1 from universe_ms2 u
   where not exists (select 1 from ms_exclude_y e where e.year=u.year and e.symbol_id=u.symbol_id)),
 b as (select u.tier, d.date, d.adj_close/lag(d.adj_close) over (partition by u.year,u.symbol_id order by d.date) - 1 r
   from u join daily_bars d on d.symbol_id=u.symbol_id and d.date between u.d0 - 7 and u.d1 where d.adj_close>0)
 select tier, date, avg(r) r, count(*) n from b where r is not null and r between -0.9 and 5 group by 1,2;
 create index on pead_bench(tier,date);
 drop table if exists pead_px;
 create table pead_px as
 select p.ctid::text eid, p.tier, p.symbol_id, p.base, x.ds, x.px, x.raw
 from pead_ev p cross join lateral (
   select array_agg(d.date order by d.date) ds, array_agg(d.adj_close order by d.date) px, array_agg(d.close order by d.date) raw
   from daily_bars d where d.symbol_id=p.symbol_id and d.date between p.base-10 and p.base+100 and d.adj_close>0) x;
 insert into runner_settings(key,value,updated_at) values('pead_build_done',now()::text,now()) on conflict (key) do update set value=excluded.value, updated_at=now();
end $$;


--
-- Name: pead_c_build(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.pead_c_build() RETURNS void
    LANGUAGE plpgsql
    SET statement_timeout TO '0'
    AS $$
begin
 create table pead_c as
 with c0 as (
  select c.id, c.tier, c.d0, e.symbol_id, c.ear, (c.eps_actual-c.eps_estimate)/nullif(c.p_1,0) sue,
    case when c.eps_actual is null or c.eps_estimate is null then null when c.eps_actual>c.eps_estimate then 'beat' when c.eps_actual<c.eps_estimate then 'miss' else 'esit' end bm,
    c.car, case when u.cikis is null then array_length(c.car,1) else (select count(*) from unnest(x.ds) d where d>c.d0 and d<=u.cikis)::int - 1 end kcut,
    x.raw[(select min(i) from generate_subscripts(x.ds,1) i where x.ds[i]>=x.base)-1] pc
  from pead_car c join pead_ev e on e.id=c.id join universe_ms2 u on u.year=e.year and u.symbol_id=e.symbol_id join pead_px2 x on x.id=c.id)
 select c0.id, c0.tier, c0.d0, c0.symbol_id, c0.ear, c0.sue, c0.bm, c0.car[1:c0.kcut] car,
   b.open/nullif(c0.pc,0)-1 gap
 from c0 left join daily_bars b on b.symbol_id=c0.symbol_id and b.date=c0.d0
 where c0.kcut>=1;
 alter table pead_c add column q_sue int, add column q_ear int, add column q_gap int;
 update pead_c p set q_sue=z.q from (select id, ntile(5) over (partition by tier, date_trunc('quarter',d0) order by sue) q from pead_c where sue is not null and abs(sue)<1) z where z.id=p.id;
 update pead_c p set q_ear=z.q from (select id, ntile(5) over (partition by tier, date_trunc('quarter',d0) order by ear) q from pead_c where ear is not null) z where z.id=p.id;
 update pead_c p set q_gap=z.q from (select id, ntile(5) over (partition by tier, date_trunc('quarter',d0) order by gap) q from pead_c where gap is not null and gap between -0.9 and 5) z where z.id=p.id;
 create table pead_w as
 select tier, k, percentile_cont(0.01) within group (order by v) lo, percentile_cont(0.99) within group (order by v) hi
 from (select tier, k, v from pead_c, unnest(car) with ordinality t(v,k) where k in (4,19,59) ) z group by 1,2;
 insert into runner_settings(key,value,updated_at) values('pead_c_done',now()::text,now()) on conflict (key) do update set value=excluded.value, updated_at=now();
end $$;


--
-- Name: pead_cat_load(text, integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.pead_cat_load(p_tier text, p_setup integer) RETURNS void
    LANGUAGE plpgsql
    SET statement_timeout TO '0'
    AS $$
begin
 delete from catalog_events where setup_id=p_setup;
 insert into catalog_events(setup_id,src_table,src_id,symbol_id,code,exchange,event_time,trigger_time,side,entry,ret_5,ret_20,ret_60,year,size_bucket,label,extra,ret_pct)
 select p_setup, 'pead_c', c.id, e.symbol_id, s.code, s.exchange, (c.d0::timestamp + interval '21 hours') at time zone 'UTC', null, 'long', b.open,
   c.car[least(4,array_length(c.car,1))], c.car[least(19,array_length(c.car,1))], c.car[least(59,array_length(c.car,1))],
   extract(year from c.d0)::int, initcap(p_tier),
   case when coalesce(t28.sig,t29.sig,t30.sig) then 'sinyal' end,
   jsonb_strip_nulls(jsonb_build_object('_bm',c.bm,'_gq',c.q_gap::text,'_sq',c.q_sue::text,
     'EPS', case c.bm when 'beat' then 'Beat' when 'miss' then 'Miss' else 'Eşit' end,
     'Gerçekleşen / beklenen EPS', coalesce(e.eps_actual::text,'—')||' / '||coalesce(e.eps_estimate::text,'—'),
     'Gap', tlp(c.gap), 'Açıklama tepkisi (grup üstü)', tlp(c.ear),
     'Sürpriz beşlisi', c.q_sue, 'Gap beşlisi', c.q_gap, 'Tepki beşlisi', c.q_ear,
     'Test sinyali', case when coalesce(t28.sig,t29.sig,t30.sig) then 'Evet' end)),
   c.car[least(59,array_length(c.car,1))]
 from pead_c c join pead_ev e on e.id=c.id join symbols s on s.id=e.symbol_id
 left join daily_bars b on b.symbol_id=e.symbol_id and b.date=c.d0
 left join t150_tr2 t28 on p_tier='micro' and t28.id=c.id
 left join t151_tr2 t29 on p_tier='small' and t29.id=c.id
 left join t152_tr2 t30 on p_tier='mid' and t30.id=c.id
 where c.tier=p_tier;
 insert into catalog_cache(setup_id, summary, stats, refreshed_at)
 select p_setup,
  (select jsonb_build_object('n',count(*),'id',p_setup,'first_time',min(event_time),'last_time',max(event_time)) from catalog_events where setup_id=p_setup),
  jsonb_build_object(
   'genel', (select jsonb_agg(x) from (select 'Tümü' grp, count(*) n, avg((ret_pct>0)::int) win, percentile_cont(0.5) within group (order by ret_pct) med,
      avg(ret_pct) filter (where ret_pct>0) avg_win, avg(ret_pct) filter (where ret_pct<=0) avg_loss,
      sum(ret_pct) filter (where ret_pct>0)/nullif(-sum(ret_pct) filter (where ret_pct<0),0) profit_factor, avg(ret_pct) expectancy
      from catalog_events where setup_id=p_setup
      union all select 'Test sinyali', count(*), avg((ret_pct>0)::int), percentile_cont(0.5) within group (order by ret_pct),
      avg(ret_pct) filter (where ret_pct>0), avg(ret_pct) filter (where ret_pct<=0), sum(ret_pct) filter (where ret_pct>0)/nullif(-sum(ret_pct) filter (where ret_pct<0),0), avg(ret_pct)
      from catalog_events where setup_id=p_setup and label='sinyal') x),
   'yil', (select jsonb_agg(x order by grp) from (select year grp, count(*) n, avg((ret_pct>0)::int) win, percentile_cont(0.5) within group (order by ret_pct) med,
      avg(ret_pct) filter (where ret_pct>0) avg_win, avg(ret_pct) filter (where ret_pct<=0) avg_loss,
      sum(ret_pct) filter (where ret_pct>0)/nullif(-sum(ret_pct) filter (where ret_pct<0),0) profit_factor, avg(ret_pct) expectancy
      from catalog_events where setup_id=p_setup group by year) x),
   'buyukluk','[]'::jsonb, 'yon','[]'::jsonb), now()
 on conflict (setup_id) do update set summary=excluded.summary, stats=excluded.stats, refreshed_at=now();
 insert into runner_settings(key,value,updated_at) values('pead_cat_'||p_tier,now()::text,now()) on conflict (key) do update set value=excluded.value, updated_at=now();
end $$;


--
-- Name: pead_v(text, double precision[], integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.pead_v(t text, car double precision[], k integer) RETURNS double precision
    LANGUAGE sql IMMUTABLE
    AS $$
 select greatest(w.lo, least(w.hi, car[least(k, array_length(car,1))])) from pead_w w where w.tier=t and w.k = case when k<=4 then 4 when k<=19 then 19 else 59 end $$;


--
-- Name: pead_v2(text, double precision[], integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.pead_v2(t text, a double precision[], kk integer) RETURNS double precision
    LANGUAGE sql IMMUTABLE
    AS $_$
 select greatest(w.lo, least(w.hi, $2[least($3, array_length($2,1))])) from pead_w w where w.tier=$1 and w.k = case when $3<=4 then 4 when $3<=19 then 19 else 59 end $_$;


--
-- Name: pf_tick(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.pf_tick() RETURNS integer
    LANGUAGE plpgsql
    AS $$
declare r record; n int := 0;
begin
  for r in select q.cik, h.status_code, h.content from pf_q q join net._http_response h on h.id=q.req where not q.done loop
    begin
      if r.status_code=200 then update pf_q set done=true, status='ok', data=(r.content::jsonb)->'units'->'USD' where cik=r.cik;
      elsif r.status_code in (429,500,502,503) then update pf_q set req=null, status='tekrar' where cik=r.cik;
      else update pf_q set done=true, status='http '||r.status_code where cik=r.cik; end if;
    exception when others then update pf_q set done=true, status='parse' where cik=r.cik; end;
  end loop;
  for r in select cik from pf_q where not done and req is null limit 4 loop
    update pf_q set req=net.http_get('https://data.sec.gov/api/xbrl/companyconcept/CIK'||lpad(r.cik::text,10,'0')||'/dei/EntityPublicFloat.json',
       headers:=jsonb_build_object('User-Agent','<GIZLI>')) where cik=r.cik; n:=n+1;
  end loop;
  if not exists (select 1 from pf_q where not done) then perform cron.unschedule('pf-q'); end if;
  return n;
end $$;


--
-- Name: phase_build(integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.phase_build(p_lim integer DEFAULT 25) RETURNS integer
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
-- Faz testi (test 66): her varyant × S&P üyesi için haftalık faz ve ileri getiriler; yalnız üyelik haftaları (2003-09-08 sonrası) saklanır
declare v record; s record; a jsonb; m int; c float8[]; d date[]; ph text[]; k int := 0; vv float8;
begin
  for v in select * from phase_variants order by variant loop
    for s in select distinct p.symbol_id id from sp500_periods p where p.symbol_id is not null
             and not exists (select 1 from phase_done x where x.variant=v.variant and x.symbol_id=p.symbol_id) limit p_lim - k loop
      a := phase_series(s.id, v.n, v.conf);
      select array_agg((e->>0)::date order by o), array_agg((e->>4)::float8 order by o), array_agg(e->>7 order by o) into d, c, ph
        from jsonb_array_elements(a) with ordinality x(e,o);
      m := coalesce(array_length(d,1),0);
      if m > 0 then
        insert into phase_weekly(variant, symbol_id, wk, phase, r1, r4, r13, r26, vol13)
        select v.variant, s.id, d[i], ph[i],
          case when i+1<=m then c[i+1]/c[i]-1 end, case when i+4<=m then c[i+4]/c[i]-1 end,
          case when i+13<=m then c[i+13]/c[i]-1 end, case when i+26<=m then c[i+26]/c[i]-1 end,
          case when i+13<=m then (select stddev_samp(c[j+1]/c[j]-1) from generate_series(i, i+12) j) end
        from generate_series(1, m) i
        where d[i] >= '2003-09-08' and c[i] > 0
          and exists (select 1 from sp500_periods p where p.symbol_id=s.id and d[i] between p.date_from and coalesce(p.date_to,'2099-01-01'))
        on conflict do nothing;
      end if;
      insert into phase_done values (v.variant, s.id) on conflict do nothing;
      k := k + 1;
    end loop;
    exit when k >= p_lim;
  end loop;
  return k;
end $$;


--
-- Name: phase_list(text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.phase_list(p_phase text) RETURNS jsonb
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
 -- Katalog: bir fazın dönemleri (S&P üyeliği içinde başlayan), yeniden eskiye (2026-11-11)
 select coalesce(jsonb_agg(jsonb_build_object('symbol_id',e.symbol_id,'code',y.code,'start',e.start_d,'end',e.end_d,'weeks',e.weeks,'open',e.last_seg) order by e.start_d desc, y.code),'[]'::jsonb)
 from cat_phase_ev e join symbols y on y.id=e.symbol_id where e.phase=p_phase $$;


--
-- Name: phase_series(bigint, integer, integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.phase_series(p_symbol bigint, p_n integer DEFAULT 2, p_conf integer DEFAULT 2) RETURNS jsonb
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
-- Faz motoru "basit, iki MA" (2026-11-04, Efe): MA10 ve MA30 (haftalık kapanış ortalamaları).
-- MA30 yükseliyor = bugünkü MA30 > 4 hafta önceki MA30; düşüyor = küçük.
-- Faz II: kapanış ve MA10, MA30'un üstünde ve MA30 yükseliyor. Faz IV: kapanış ve MA10, MA30'un altında ve MA30 düşüyor.
-- Diğer her durum: önceki faz II/III ise III, IV/I ise I. Her geçiş p_conf hafta üst üste teyit (varsayılan 2).
-- p_n kullanılmaz (eski arayüzle uyum için duruyor).
-- Çıktı: [hafta, açılış, yüksek, düşük, kapanış, MA10, MA30, faz, null, null, geçiş nedeni, MA30 4 hafta değişimi, null, null, null, null]
declare
  o jsonb := '[]'; op float8[]; h float8[]; l float8[]; c float8[]; dts date[]; m10 float8[]; m30 float8[];
  n int; i int; ph text := null; pph text; v float8; slope float8; rsn text; want text; cand text; cnt int := 0;
begin
  select array_agg(wk order by wk), array_agg(op_ order by wk), array_agg(hi order by wk), array_agg(lo order by wk), array_agg(cl order by wk)
    into dts, op, h, l, c
  from (select date_trunc('week', date)::date wk,
               (array_agg(coalesce(open,close)*coalesce(adj_factor,1) order by date))[1] op_,
               max(high*coalesce(adj_factor,1)) hi, min(low*coalesce(adj_factor,1)) lo,
               (array_agg(close*coalesce(adj_factor,1) order by date desc))[1] cl
        from daily_bars where symbol_id=p_symbol group by 1) x;
  n := coalesce(array_length(dts,1),0);
  if n = 0 then return '[]'; end if;
  m10 := array_fill(null::float8, array[n]); m30 := array_fill(null::float8, array[n]);
  for i in 1..n loop
    if i >= 10 then select avg(x) into v from unnest(c[i-9:i]) x; m10[i] := v; end if;
    if i >= 30 then select avg(x) into v from unnest(c[i-29:i]) x; m30[i] := v; end if;
  end loop;
  for i in 1..n loop
    rsn := null; slope := null; pph := ph;
    if i > 34 then
      slope := m30[i] / m30[i-4] - 1;
      want := case when c[i] > m30[i] and m10[i] > m30[i] and slope > 0 then 'II'
                   when c[i] < m30[i] and m10[i] < m30[i] and slope < 0 then 'IV'
                   else case when ph in ('IV','I') then 'I' else 'III' end end;
      if want = cand then cnt := cnt + 1; else cand := want; cnt := 1; end if;
      if cnt >= p_conf and want is distinct from ph and not (ph is null and want in ('I','III')) then
        ph := want;
        rsn := case want
          when 'II' then 'Fiyat ve MA10, MA30 üstünde; MA30 yükseliyor'
          when 'IV' then 'Fiyat ve MA10, MA30 altında; MA30 düşüyor'
          when 'III' then case when c[i] < m30[i] then 'Fiyat MA30 altına indi' when m10[i] < m30[i] then 'MA10, MA30 altına indi' else 'MA30 düşmeye döndü' end
          else case when c[i] > m30[i] then 'Fiyat MA30 üstüne çıktı' when m10[i] > m30[i] then 'MA10, MA30 üstüne çıktı' else 'MA30 yükselmeye döndü' end end;
        if p_conf > 1 then rsn := rsn || ' (' || p_conf || ' hafta)'; end if;
      end if;
    end if;
    o := o || jsonb_build_array(jsonb_build_array(dts[i], round(op[i]::numeric,4), round(h[i]::numeric,4), round(l[i]::numeric,4), round(c[i]::numeric,4),
          round(m10[i]::numeric,4), round(m30[i]::numeric,4), ph, null, null, rsn, round(slope::numeric,4), null, null, null, null));
  end loop;
  return o;
end $$;


--
-- Name: phase_series_ma30(bigint, integer, integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.phase_series_ma30(p_symbol bigint, p_n integer DEFAULT 2, p_conf integer DEFAULT 2) RETURNS jsonb
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
-- Faz motoru "basit" (2026-11-04, Efe): yalnız MA30 (haftalık kapanış ortalaması).
-- MA30 yükseliyor = bugünkü MA30 > 4 hafta önceki MA30; düşüyor = küçük.
-- Faz II: kapanış MA30 üstünde ve MA30 yükseliyor. Faz IV: kapanış MA30 altında ve MA30 düşüyor.
-- Diğer her durum: önceki faz II/III ise III, IV/I ise I. Her geçiş p_conf hafta üst üste teyit (varsayılan 2).
-- p_n kullanılmaz (eski arayüzle uyum için duruyor).
-- Çıktı: [hafta, açılış, yüksek, düşük, kapanış, MA10, MA30, faz, null, null, geçiş nedeni, MA30 4 hafta değişimi, null, null, null, null]
declare
  o jsonb := '[]'; op float8[]; h float8[]; l float8[]; c float8[]; dts date[]; m10 float8[]; m30 float8[];
  n int; i int; ph text := null; pph text; v float8; slope float8; rsn text; want text; cand text; cnt int := 0;
begin
  select array_agg(wk order by wk), array_agg(op_ order by wk), array_agg(hi order by wk), array_agg(lo order by wk), array_agg(cl order by wk)
    into dts, op, h, l, c
  from (select date_trunc('week', date)::date wk,
               (array_agg(coalesce(open,close)*coalesce(adj_factor,1) order by date))[1] op_,
               max(high*coalesce(adj_factor,1)) hi, min(low*coalesce(adj_factor,1)) lo,
               (array_agg(close*coalesce(adj_factor,1) order by date desc))[1] cl
        from daily_bars where symbol_id=p_symbol group by 1) x;
  n := coalesce(array_length(dts,1),0);
  if n = 0 then return '[]'; end if;
  m10 := array_fill(null::float8, array[n]); m30 := array_fill(null::float8, array[n]);
  for i in 1..n loop
    if i >= 10 then select avg(x) into v from unnest(c[i-9:i]) x; m10[i] := v; end if;
    if i >= 30 then select avg(x) into v from unnest(c[i-29:i]) x; m30[i] := v; end if;
  end loop;
  for i in 1..n loop
    rsn := null; slope := null; pph := ph;
    if i > 34 then
      slope := m30[i] / m30[i-4] - 1;
      want := case when c[i] > m30[i] and slope > 0 then 'II'
                   when c[i] < m30[i] and slope < 0 then 'IV'
                   else case when ph in ('IV','I') then 'I' else 'III' end end;
      if want = cand then cnt := cnt + 1; else cand := want; cnt := 1; end if;
      if cnt >= p_conf and want is distinct from ph and not (ph is null and want in ('I','III')) then
        ph := want;
        rsn := case want
          when 'II' then 'Fiyat MA30 üstünde, MA30 yükseliyor'
          when 'IV' then 'Fiyat MA30 altında, MA30 düşüyor'
          when 'III' then case when c[i] < m30[i] then 'Fiyat MA30 altına indi' else 'MA30 düşmeye döndü' end
          else case when c[i] > m30[i] then 'Fiyat MA30 üstüne çıktı' else 'MA30 yükselmeye döndü' end end;
        if p_conf > 1 then rsn := rsn || ' (' || p_conf || ' hafta)'; end if;
      end if;
    end if;
    o := o || jsonb_build_array(jsonb_build_array(dts[i], round(op[i]::numeric,4), round(h[i]::numeric,4), round(l[i]::numeric,4), round(c[i]::numeric,4),
          round(m10[i]::numeric,4), round(m30[i]::numeric,4), ph, null, null, rsn, round(slope::numeric,4), null, null, null, null));
  end loop;
  return o;
end $$;


--
-- Name: phase_series_v1(bigint, integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.phase_series_v1(p_symbol bigint, p_n integer DEFAULT 2) RETURNS jsonb
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
-- Faz motoru (haftalık). Kurallar:
-- Haftalık bar: düzeltilmiş OHLC (ham × adj_factor), hafta pazartesi başlar.
-- MA10, MA30: haftalık kapanış ortalaması. MA30 yükseliyor = MA30 > 4 hafta önceki MA30.
-- Swing high: high, önceki ve sonraki N haftanın en yükseği. N hafta sonra kesinleşir (ileriye bakış yok).
-- Yukarı kırılım: kapanış > son kesinleşmiş swing high. Aşağı kırılım: kapanış < son kesinleşmiş swing low.
-- II: yukarı kırılım + kapanış > MA30 + MA30 yükseliyor.  IV: aşağı kırılım + kapanış < MA30 + MA30 düşüyor.
-- II'den çıkış: aşağı kırılım (IV şartı yoksa III) veya kesinleşen daha düşük swing high (III).
-- IV'ten çıkış: yukarı kırılım (II şartı yoksa I) veya kesinleşen daha yüksek swing low (I).
-- I ve III aynı yatay yapı; I düşüşten, III yükselişten sonra. I/III'te II veya IV şartı oluşursa geçiş.
declare
  o jsonb := '[]'; op float8[]; h float8[]; l float8[]; c float8[]; dts date[]; m10 float8[]; m30 float8[];
  n int; i int; k int; ph text := null; sh float8; sl float8; psh float8; psl float8; v float8;
  ish boolean; isl boolean; up boolean; dn boolean; rising boolean; falling boolean;
begin
  select array_agg(wk order by wk), array_agg(op_ order by wk), array_agg(hi order by wk), array_agg(lo order by wk), array_agg(cl order by wk)
    into dts, op, h, l, c
  from (select date_trunc('week', date)::date wk,
               (array_agg(coalesce(open,close)*coalesce(adj_factor,1) order by date))[1] op_,
               max(high*coalesce(adj_factor,1)) hi, min(low*coalesce(adj_factor,1)) lo,
               (array_agg(close*coalesce(adj_factor,1) order by date desc))[1] cl
        from daily_bars where symbol_id=p_symbol group by 1) x;
  n := coalesce(array_length(dts,1),0);
  if n = 0 then return '[]'; end if;
  m10 := array_fill(null::float8, array[n]); m30 := array_fill(null::float8, array[n]);
  for i in 1..n loop
    if i >= 10 then select avg(x) into v from unnest(c[i-9:i]) x; m10[i] := v; end if;
    if i >= 30 then select avg(x) into v from unnest(c[i-29:i]) x; m30[i] := v; end if;
  end loop;
  for i in 1..n loop
    k := i - p_n; ish := false; isl := false;
    if k > p_n then
      ish := h[k] = (select max(x) from unnest(h[k-p_n:i]) x) and h[k] > (select max(x) from unnest(h[k-p_n:k-1]) x);
      isl := l[k] = (select min(x) from unnest(l[k-p_n:i]) x) and l[k] < (select min(x) from unnest(l[k-p_n:k-1]) x);
      if ish then psh := sh; sh := h[k]; end if;
      if isl then psl := sl; sl := l[k]; end if;
    end if;
    rising := i > 34 and m30[i] > m30[i-4];
    falling := i > 34 and m30[i] < m30[i-4];
    up := sh is not null and c[i] > sh; dn := sl is not null and c[i] < sl;
    if i > 34 then
      if up and c[i] > m30[i] and rising then ph := 'II';
      elsif dn and c[i] < m30[i] and falling then ph := 'IV';
      elsif ph = 'II' and (dn or (ish and psh is not null and sh < psh)) then ph := 'III';
      elsif ph = 'IV' and (up or (isl and psl is not null and sl > psl)) then ph := 'I';
      end if;
    end if;
    o := o || jsonb_build_array(jsonb_build_array(dts[i], round(op[i]::numeric,4), round(h[i]::numeric,4), round(l[i]::numeric,4), round(c[i]::numeric,4),
          round(m10[i]::numeric,4), round(m30[i]::numeric,4), ph,
          case when ish then dts[k] end, case when isl then dts[k] end));
  end loop;
  return o;
end $$;


--
-- Name: phase_series_v3(bigint, integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.phase_series_v3(p_symbol bigint, p_n integer DEFAULT 2) RETURNS jsonb
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
-- Faz motoru (haftalık). Kurallar:
-- Haftalık bar: düzeltilmiş OHLC (ham × adj_factor), hafta pazartesi başlar.
-- MA10, MA30: haftalık kapanış ortalaması. MA30 yükseliyor = MA30 > 4 hafta önceki MA30.
-- Swing high: high, önceki ve sonraki N haftanın en yükseği. N hafta sonra kesinleşir (ileriye bakış yok).
-- Yukarı kırılım: kapanış > son kesinleşmiş swing high. Aşağı kırılım: kapanış < son kesinleşmiş swing low.
-- II: yukarı kırılım + kapanış > MA30 + MA30 yükseliyor.  IV: aşağı kırılım + kapanış < MA30 + MA30 düşüyor.
-- v3 (2026-11-04): MA30 yönü 3 durum (±%1 / 4 hafta). II'de MA30 yükselmeyi bırakırsa III; IV'te MA30 düşmeyi bırakırsa I.
-- v2: II'den III'e: aşağı kırılım + kapanış MA30 altı (IV şartı yoksa). MA30 üstündeki geri çekilmeler II sayılır.
-- IV'ten I'e: yukarı kırılım + kapanış MA30 üstü (II şartı yoksa). Daha düşük tepe / daha yüksek dip kuralı kaldırıldı.
-- I ve III aynı yatay yapı; I düşüşten, III yükselişten sonra. I/III'te II veya IV şartı oluşursa geçiş.
declare
  o jsonb := '[]'; op float8[]; h float8[]; l float8[]; c float8[]; dts date[]; m10 float8[]; m30 float8[];
  n int; i int; k int; ph text := null; sh float8; sl float8; psh float8; psl float8; v float8;
  ish boolean; isl boolean; up boolean; dn boolean; rising boolean; falling boolean;
begin
  select array_agg(wk order by wk), array_agg(op_ order by wk), array_agg(hi order by wk), array_agg(lo order by wk), array_agg(cl order by wk)
    into dts, op, h, l, c
  from (select date_trunc('week', date)::date wk,
               (array_agg(coalesce(open,close)*coalesce(adj_factor,1) order by date))[1] op_,
               max(high*coalesce(adj_factor,1)) hi, min(low*coalesce(adj_factor,1)) lo,
               (array_agg(close*coalesce(adj_factor,1) order by date desc))[1] cl
        from daily_bars where symbol_id=p_symbol group by 1) x;
  n := coalesce(array_length(dts,1),0);
  if n = 0 then return '[]'; end if;
  m10 := array_fill(null::float8, array[n]); m30 := array_fill(null::float8, array[n]);
  for i in 1..n loop
    if i >= 10 then select avg(x) into v from unnest(c[i-9:i]) x; m10[i] := v; end if;
    if i >= 30 then select avg(x) into v from unnest(c[i-29:i]) x; m30[i] := v; end if;
  end loop;
  for i in 1..n loop
    k := i - p_n; ish := false; isl := false;
    if k > p_n then
      ish := h[k] = (select max(x) from unnest(h[k-p_n:i]) x) and h[k] > (select max(x) from unnest(h[k-p_n:k-1]) x);
      isl := l[k] = (select min(x) from unnest(l[k-p_n:i]) x) and l[k] < (select min(x) from unnest(l[k-p_n:k-1]) x);
      if ish then psh := sh; sh := h[k]; end if;
      if isl then psl := sl; sl := l[k]; end if;
    end if;
    -- MA30 yönü (3 durum): 4 haftalık değişim > +%1 yükselen, < −%1 düşen, arası yatay
    rising := i > 34 and m30[i] > m30[i-4] * 1.01;
    falling := i > 34 and m30[i] < m30[i-4] * 0.99;
    up := sh is not null and c[i] > sh; dn := sl is not null and c[i] < sl;
    if i > 34 then
      if up and c[i] > m30[i] and rising then ph := 'II';
      elsif dn and c[i] < m30[i] and falling then ph := 'IV';
      elsif ph = 'II' and (not rising or (dn and c[i] < m30[i])) then ph := 'III';
      elsif ph = 'IV' and (not falling or (up and c[i] > m30[i])) then ph := 'I';
      end if;
    end if;
    o := o || jsonb_build_array(jsonb_build_array(dts[i], round(op[i]::numeric,4), round(h[i]::numeric,4), round(l[i]::numeric,4), round(c[i]::numeric,4),
          round(m10[i]::numeric,4), round(m30[i]::numeric,4), ph,
          case when ish then dts[k] end, case when isl then dts[k] end));
  end loop;
  return o;
end $$;


--
-- Name: phase_series_v5(bigint, integer, integer, double precision); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.phase_series_v5(p_symbol bigint, p_n integer DEFAULT 2, p_conf integer DEFAULT 2, p_thr double precision DEFAULT 0.01) RETURNS jsonb
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
-- Faz motoru v5 (2026-11-04, test 66'da sabitlendi). Kurallar değişmedi; v5.1 yalnız açıklama alanları ekler.
-- Haftalık bar, düzeltilmiş OHLC (ham × adj_factor), hafta pazartesi başlar. MA10, MA30: haftalık kapanış ortalaması.
-- MA30 yönü: 4 haftalık değişim > +p_thr yükselen, < −p_thr düşen, arası yatay.
-- Swing high/low: önceki ve sonraki N haftanın en yükseği/en düşüğü; N hafta sonra kesinleşir.
-- Geçişler p_conf hafta üst üste teyit: II (kapanış > son tepe/aralık tepesi, > MA30, MA30 yükselen), IV (tersi),
-- II→III (MA30 yükselen değil veya kapanış < son dip ve < MA30), IV→I (MA30 düşen değil veya kapanış > son tepe ve > MA30).
-- I/III yatay aralık: girişte son swing'lerle başlar, faz boyunca genişler (kırılım teyidi sürerken genişlemez).
-- Çıktı: [hafta, açılış, yüksek, düşük, kapanış, MA10, MA30, faz, kesinleşen SH haftası, kesinleşen SL haftası,
--         geçiş nedeni, MA30 4 hafta değişimi, son tepe, son dip, aralık tepesi, aralık dibi]
declare
  o jsonb := '[]'; op float8[]; h float8[]; l float8[]; c float8[]; dts date[]; m10 float8[]; m30 float8[];
  n int; i int; k int; ph text := null; pph text; sh float8; sl float8; v float8; rh float8; rl float8; slope float8; rsn text;
  ish boolean; isl boolean; up boolean; dn boolean; rising boolean; falling boolean; inrange boolean;
  tII boolean; tIV boolean; tIII boolean; tI boolean; nII int := 0; nIV int := 0; nIII int := 0; nI int := 0;
begin
  select array_agg(wk order by wk), array_agg(op_ order by wk), array_agg(hi order by wk), array_agg(lo order by wk), array_agg(cl order by wk)
    into dts, op, h, l, c
  from (select date_trunc('week', date)::date wk,
               (array_agg(coalesce(open,close)*coalesce(adj_factor,1) order by date))[1] op_,
               max(high*coalesce(adj_factor,1)) hi, min(low*coalesce(adj_factor,1)) lo,
               (array_agg(close*coalesce(adj_factor,1) order by date desc))[1] cl
        from daily_bars where symbol_id=p_symbol group by 1) x;
  n := coalesce(array_length(dts,1),0);
  if n = 0 then return '[]'; end if;
  m10 := array_fill(null::float8, array[n]); m30 := array_fill(null::float8, array[n]);
  for i in 1..n loop
    if i >= 10 then select avg(x) into v from unnest(c[i-9:i]) x; m10[i] := v; end if;
    if i >= 30 then select avg(x) into v from unnest(c[i-29:i]) x; m30[i] := v; end if;
  end loop;
  for i in 1..n loop
    k := i - p_n; ish := false; isl := false; rsn := null; slope := null;
    if k > p_n then
      ish := h[k] = (select max(x) from unnest(h[k-p_n:i]) x) and h[k] > (select max(x) from unnest(h[k-p_n:k-1]) x);
      isl := l[k] = (select min(x) from unnest(l[k-p_n:i]) x) and l[k] < (select min(x) from unnest(l[k-p_n:k-1]) x);
      if ish then sh := h[k]; end if;
      if isl then sl := l[k]; end if;
    end if;
    pph := ph;
    if i > 34 then
      slope := m30[i] / m30[i-4] - 1;
      rising := slope > p_thr; falling := slope < -p_thr;
      up := sh is not null and c[i] > sh; dn := sl is not null and c[i] < sl;
      inrange := ph in ('I','III');
      if inrange then
        tII := c[i] > rh and c[i] > m30[i] and rising; tIV := c[i] < rl and c[i] < m30[i] and falling;
        tIII := false; tI := false;
      else
        tII := up and c[i] > m30[i] and rising; tIV := dn and c[i] < m30[i] and falling;
        tIII := ph = 'II' and (not rising or (dn and c[i] < m30[i]));
        tI := ph = 'IV' and (not falling or (up and c[i] > m30[i]));
      end if;
      nII := case when tII then nII+1 else 0 end; nIV := case when tIV then nIV+1 else 0 end;
      nIII := case when tIII then nIII+1 else 0 end; nI := case when tI then nI+1 else 0 end;
      if nII >= p_conf and ph is distinct from 'II' then ph := 'II';
        rsn := case when inrange then 'Aralığın tepesi kırıldı' else 'Son tepe kırıldı' end || ', fiyat MA30 üstünde, MA30 yükseliyor';
      elsif nIV >= p_conf and ph is distinct from 'IV' then ph := 'IV';
        rsn := case when inrange then 'Aralığın dibi kırıldı' else 'Son dip kırıldı' end || ', fiyat MA30 altında, MA30 düşüyor';
      elsif nIII >= p_conf then ph := 'III';
        rsn := case when not rising then 'MA30 yükselmeyi bıraktı' else 'Son dip kırıldı ve fiyat MA30 altına indi' end;
      elsif nI >= p_conf then ph := 'I';
        rsn := case when not falling then 'MA30 düşmeyi bıraktı' else 'Son tepe kırıldı ve fiyat MA30 üstüne çıktı' end;
      end if;
      if rsn is not null and p_conf > 1 then rsn := rsn || ' (' || p_conf || ' hafta teyit)'; end if;
      if ph is distinct from pph then nII := 0; nIV := 0; nIII := 0; nI := 0; end if;
    end if;
    if ph in ('I','III') then
      if ph is distinct from pph then rh := greatest(coalesce(sh, h[i]), h[i]); rl := least(coalesce(sl, l[i]), l[i]);
      elsif nII = 0 and nIV = 0 then rh := greatest(rh, h[i]); rl := least(rl, l[i]); end if;
    end if;
    o := o || jsonb_build_array(jsonb_build_array(dts[i], round(op[i]::numeric,4), round(h[i]::numeric,4), round(l[i]::numeric,4), round(c[i]::numeric,4),
          round(m10[i]::numeric,4), round(m30[i]::numeric,4), ph,
          case when ish then dts[k] end, case when isl then dts[k] end,
          rsn, round(slope::numeric,4), round(sh::numeric,4), round(sl::numeric,4),
          case when ph in ('I','III') then round(rh::numeric,4) end, case when ph in ('I','III') then round(rl::numeric,4) end));
  end loop;
  return o;
end $$;


--
-- Name: pilot_tick(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.pilot_tick() RETURNS integer
    LANGUAGE plpgsql
    AS $$
declare k text; r record; n int := 0;
begin
  select value into k from runner_settings where key='av_key';
  for r in select q.av_code, h.content from pilot_q q join net._http_response h on h.id=q.req where not q.done loop
    begin
      if r.content ilike '%burst%' or r.content ilike '%rate limit%' then update pilot_q set req=null, status='rate' where av_code=r.av_code;
      elsif r.content like '%"data"%' then update pilot_q set done=true, status='ok', data=(r.content::jsonb)->'data' where av_code=r.av_code;
      else update pilot_q set done=true, status=left(r.content,100) where av_code=r.av_code; end if;
    exception when others then update pilot_q set done=true, status='parse' where av_code=r.av_code; end;
  end loop;
  for r in select av_code from pilot_q where not done and req is null limit 1 loop
    update pilot_q set req=net.http_get('https://www.alphavantage.co/query?function=SPLITS&symbol='||r.av_code||'&apikey='||k) where av_code=r.av_code; n:=n+1;
  end loop;
  if not exists (select 1 from pilot_q where not done) then perform cron.unschedule('pilot-q'); end if;
  return n;
end $$;


--
-- Name: pl_tick(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.pl_tick() RETURNS integer
    LANGUAGE plpgsql
    AS $$
declare r record; n int := 0; t0 timestamptz := clock_timestamp();
begin
  -- 2026-11-12: paralel cron'lar için skip locked; 75 sn dolunca dur (zaman aşımı tüm partiyi geri alıyordu)
  for r in select symbol_id from pl_q where not done limit 40 for update skip locked loop
    exit when clock_timestamp() - t0 > interval '75 seconds';
    begin perform post_load(r.symbol_id); update pl_q set done=true where symbol_id=r.symbol_id;
    exception when others then update pl_q set done=true, err=left(sqlerrm,200) where symbol_id=r.symbol_id; end;
    n := n+1;
  end loop;
  return n;
end $$;


--
-- Name: post_batch(integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.post_batch(p_batch integer) RETURNS integer
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare r record; n int := 0;
begin
  for r in select symbol_id from load_batches where batch=p_batch and processed_at is null loop
    perform post_load(r.symbol_id); n := n + 1;
  end loop;
  return n;
end $$;


--
-- Name: post_batch(integer, integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.post_batch(p_batch integer, p_limit integer DEFAULT 100000) RETURNS integer
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare r record; n int := 0;
begin
  for r in select symbol_id from load_batches where batch=p_batch and processed_at is null order by symbol_id limit p_limit loop
    perform post_load(r.symbol_id); n := n + 1;
  end loop;
  return n;
end $$;


--
-- Name: post_load(bigint); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.post_load(p_symbol bigint) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
begin
  perform trim_dead(p_symbol);
  perform adj_compute(p_symbol);
  perform spin_split_auto(p_symbol);
  perform dq_run_all(p_symbol::int);
  update load_batches set processed_at=now() where symbol_id=p_symbol;
end $$;


--
-- Name: prod_events(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.prod_events() RETURNS jsonb
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
-- Katalog AR_URUN: yeni ürün teyidi olayları (test 90 / 92). Çıktı: [id, symbol_id, code, ürün, görüşme, giriş, +21, +63, +126, 1/3/6 ay ATR, yıl, cümle, konuşan, eps sürprizi, büyüklük]
with ev as (
  select k.id, k.symbol_id, s.code, k.product, k.size, k.reported, k.sent, k.title, t.d0, t.c0, t.atr, t.c21, t.c63, t.c126, t.surprise_pct
  from av19_cand k join symbols s on s.id=k.symbol_id
  join (select symbol_id, reported, d0, c0, atr, c21, c63, c126, surprise_pct from t90 where ev union all select symbol_id, reported, d0, c0, atr, c21, c63, c126, surprise_pct from t92 where ev) t on t.symbol_id=k.symbol_id and t.reported=k.reported
  where k.keep)
select coalesce(jsonb_agg(jsonb_build_array(e.id, e.symbol_id, e.code, e.product, e.reported, e.d0,
  (select b.date from daily_bars b where b.symbol_id=e.symbol_id and b.date>e.d0 order by b.date offset 20 limit 1),
  (select b.date from daily_bars b where b.symbol_id=e.symbol_id and b.date>e.d0 order by b.date offset 62 limit 1),
  (select b.date from daily_bars b where b.symbol_id=e.symbol_id and b.date>e.d0 order by b.date offset 125 limit 1),
  round(((e.c21-e.c0)/nullif(e.atr,0))::numeric,2), round(((e.c63-e.c0)/nullif(e.atr,0))::numeric,2), round(((e.c126-e.c0)/nullif(e.atr,0))::numeric,2),
  extract(year from e.reported)::int, e.sent, e.title, e.surprise_pct, e.size) order by e.reported), '[]'::jsonb) from ev e
$$;


--
-- Name: prod_series(bigint, date, date); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.prod_series(p_symbol bigint, p_from date, p_to date) RETURNS jsonb
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
-- Katalog AR_URUN grafiği: düzeltilmiş günlük fiyat + 50 MA. [tarih, açılış, yüksek, düşük, kapanış, MA50]
with b as (select date, open*adj_factor o, high*adj_factor h, low*adj_factor l, close*adj_factor c, avg(close*adj_factor) over (order by date rows 49 preceding) ma, count(*) over (order by date rows 49 preceding) n
  from daily_bars where symbol_id=p_symbol and close>0 and adj_factor>0 and date between p_from-100 and p_to)
select coalesce(jsonb_agg(jsonb_build_array(date, round(o::numeric,4), round(h::numeric,4), round(l::numeric,4), round(c::numeric,4), case when n=50 then round(ma::numeric,4) end) order by date), '[]'::jsonb) from b where date>=p_from
$$;


--
-- Name: prune_illiquid(bigint, numeric); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.prune_illiquid(p_symbol_id bigint, p_min numeric DEFAULT 1000000) RETURNS boolean
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare mx numeric;
begin
  if not exists (select 1 from symbols where id=p_symbol_id and exchange='US' and type='hisse') then return false; end if;
  select max(m) into mx from (
    select percentile_cont(0.5) within group (order by adj_close::numeric * volume) m
    from daily_bars where symbol_id = p_symbol_id group by date_trunc('month', date)) t;
  if mx is null or mx >= p_min then return false; end if;
  delete from daily_bars where symbol_id = p_symbol_id;
  update symbols set extra = coalesce(extra,'{}'::jsonb) || jsonb_build_object('illiquid', true, 'max_month_median_dollar_vol', round(mx)) where id = p_symbol_id;
  insert into data_loads(table_name, source, symbol_id, row_count) values ('daily_bars', 'prune_illiquid', p_symbol_id, 0);
  return true;
end $$;


--
-- Name: pump_dl_tick(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.pump_dl_tick() RETURNS void
    LANGUAGE plpgsql
    SET statement_timeout TO '50s'
    AS $$
declare r record; k text; v_n int;
begin
  -- yanıtları işle
  for r in select d.symbol_id, d.code, h.status_code, h.content from pump_dl d join net._http_response h on h.id=d.req where not d.done limit 20 loop
    if r.status_code=200 and left(r.content,1)='[' then
      insert into daily_bars(symbol_id, date, open, high, low, close, adj_close, volume, adj_factor)
      select r.symbol_id, (x->>'date')::date, (x->>'open')::float8, (x->>'high')::float8, (x->>'low')::float8, (x->>'close')::float8, (x->>'adjusted_close')::float8, (x->>'volume')::float8::bigint,
        (x->>'adjusted_close')::float8 / nullif((x->>'close')::float8,0)
      from jsonb_array_elements(r.content::jsonb) x where (x->>'close') is not null
      on conflict do nothing;
      get diagnostics v_n = row_count;
      update pump_dl set done=true, n=v_n where symbol_id=r.symbol_id;
    else
      update pump_dl set done=true, err=left(coalesce(r.content,'?'),200) where symbol_id=r.symbol_id;
    end if;
  end loop;
  -- yeni istekler
  select value into k from runner_settings where key='eodhd_api_key';
  for r in select symbol_id, code from pump_dl where req is null order by symbol_id limit 6 for update skip locked loop
    update pump_dl set req = net.http_get(format('https://eodhd.com/api/eod/%s.US?from=2018-06-01&fmt=json&api_token=%s', r.code, k), timeout_milliseconds := 60000) where symbol_id=r.symbol_id;
  end loop;
  if not exists (select 1 from pump_dl where not done) then perform cron.unschedule('pump-dl'); end if;
end $$;


--
-- Name: r1(double precision, integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.r1(x double precision, d integer DEFAULT 1) RETURNS numeric
    LANGUAGE sql IMMUTABLE
    AS $$ select round(x::numeric, d) $$;


--
-- Name: rank_ms(integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.rank_ms(p_year integer) RETURNS integer
    LANGUAGE plpgsql
    SET statement_timeout TO '0'
    AS $$
declare rd date; n int;
begin
  -- Mid/small/micro yıllık sıralama (Efe onayı 2026-11-12): mayıs son işlem günü, 1 Temmuz–30 Haziran geçerli
  select max(date) into rd from daily_bars where symbol_id=50666 and date < make_date(p_year,6,1);
  delete from universe_ms where year=p_year;
  with cand as (
    select y.id, lpad(coalesce(c.cik, (select s.cik from sec_sic s where y.code = any(s.tickers) limit 1))::text,10,'0') cik
    from symbols y left join cik_lu c on c.symbol_id=y.id
    where ((y.extra->>'evren')::boolean or y.id in (select symbol_id from sp500_periods))
      and not exists (select 1 from sp500_periods p where p.symbol_id=y.id and rd >= p.date_from and rd <= coalesce(p.date_to,'9999-12-31'))),
  px as (select c.id, c.cik, b.close,
     (select avg(b2.close*b2.volume) from (select close, volume from daily_bars x where x.symbol_id=c.id and x.date<=rd order by x.date desc limit 20) b2) adv
    from cand c join daily_bars b on b.symbol_id=c.id and b.date=rd),
  sh as (select px.*, coalesce(
     (select s.shares from (select shares, filed, d from sec_cc_shares where cik=px.cik union all select shares, filed, d from sec_wa_shares where cik=px.cik) s
       where s.filed<=rd and s.d>=rd-400 order by s.filed desc, s.d desc limit 1),
     (select h.shares from shares_history h where h.symbol_id=px.id and h.date<=rd and h.date>=rd-400 order by h.date desc limit 1)) shares
    from px),
  m as (select *, close*shares mcap from sh where shares>0),
  ms as (select *, row_number() over (order by mcap desc) rk from m where close>5 and adv>=2e6)
  insert into universe_ms(year, rank_date, symbol_id, close, shares, mcap, adv, tier, rk)
  select p_year, rd, m.id, m.close, m.shares, m.mcap, m.adv,
    case when ms.rk<=800 then 'mid' when ms.rk<=2800 then 'small' when m.adv>=5e5 then 'micro' end, ms.rk
  from m left join ms on ms.id=m.id
  where ms.rk is not null or m.adv>=5e5;
  get diagnostics n=row_count; return n;
end $$;


--
-- Name: rank_ms2(integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.rank_ms2(p_year integer) RETURNS integer
    LANGUAGE plpgsql
    AS $_$
declare rd date; n int;
begin
  -- Mid/small/micro yıllık sıralama (Efe onayı 2026-11-12, düzeltmeler 2026-11-13).
  -- Evren: univ_map (SEC işletme şirketi ↔ EODHD sembolü). rd = mayıs son işlem günü; 1 Temmuz–30 Haziran geçerli.
  -- Hariç: o gün S&P 500 üyesi CIK'ler (sp_cik; isim değişikliği eşleşmeleri 2026-11-13 tamamlandı), LP/MLP, ms_exclude listesi.
  -- Aynı CIK'ten tek sembol: serisi en geç biten, eşitse en yüksek nominal hacim.
  -- Ham fiyat: kapanış × (sonraki, fiyatta görünmeyen split oranları) — EODHD bazı eski serilerde kapanışı sonraki ters split'lere göre düzeltilmiş veriyor.
  -- Nominal hacim (20 gün ort.): kapanış×hacim×vol_factor×split_factor (ham adet × ham fiyat). 2026-11-14: Alpha Vantage ham hacimle 40 örnekte 36 doğru; eski "devir %0,5'e yakın olan" seçimi yanlış adayı seçiyordu. Bu aday günlük devri %100'ü aşarsa (ters split serilerinde EODHD hacmi düzeltilmemiş) kapanış×hacim kullanılır.
  -- Adet sağlaması: günlük devir > %100 → adet ×1000; devir < %0,01 ya da piyasa değeri > $300B → adet ÷1000; sonra devir %0,001–%100 ve piyasa değeri < $300B değilse hisse dışarıda (SEC/EODHD bin kat hataları; meme hisselerde %50 devir gerçek olabilir). Piyasa değeri ≥ $2T dışarıda.
  -- Float sağlaması (2026-11-13): SEC public float ile oran 0,5 altı/20 üstüyse ms_mcap_fix çarpanı (float birim hatasıysa 1, değilse float oranına çekilir).
  -- Piyasa değeri testi (2026-11-14): ms_mcap_set = SEC önceki+sonraki dosya uyumlu adet ya da EODHD ile düzeltilmiş değer; ms_exclude_y = doğrulanamayan hisse-yıllar dışarıda. Micro üst sınırı 300M$ (Efe onayı).
  -- Mid 800 + small 2000: ham fiyat > $5, nominal hacim ≥ 1M$. Micro: sonraki 2000, nominal hacim ≥ 250 bin $.
  select max(date) into rd from daily_bars where symbol_id=50666 and date < make_date(p_year,6,1);
  delete from universe_ms2 where year=p_year;
  with spc as (select distinct c.cik from sp_cik c join sp500_periods p on p.symbol_id=c.symbol_id where c.cik is not null and rd between p.date_from and coalesce(p.date_to,'9999-12-31')),
  cand as (select distinct y.id, m.cik from univ_map m join symbols y on y.code=m.code and y.exchange='US' where m.cik not in (select cik from spc) and btrim(coalesce(y.name,'')) !~* '(\mL\.?P\.?$|\mLP\M|limited partnership)'
     and not exists (select 1 from ms_exclude e where e.symbol_id=y.id)
     and y.code !~ '(-WS|-WT|-W$|-U$|-R$|\.W$|\.U$|\.WS)' and coalesce(y.name,'') !~* '\mwarrants?\M'
     and not exists (select 1 from sp500_periods p where p.symbol_id=y.id and rd between p.date_from and coalesce(p.date_to,'9999-12-31'))),
  px as (select c.id, c.cik,
     b.close * coalesce((select exp(sum(ln(s.factor))) from corp_splits s where s.symbol_id=c.id and s.kind='split' and not s.in_price and s.factor>0 and s.date>rd),1) close,
     x.a adv_a, x.b adv_b,
     (select max(z.date) from daily_bars z where z.symbol_id=c.id) last_d
    from cand c join daily_bars b on b.symbol_id=c.id and b.date=rd
    cross join lateral (select avg(q.close*q.volume) a, avg(q.close*q.volume*coalesce(q.vol_factor,1)*coalesce(q.split_factor,1)) b
                        from (select close, volume, vol_factor, split_factor from daily_bars z where z.symbol_id=c.id and z.date<=rd and z.date>rd-40 order by z.date desc limit 20) q) x),
  one as (select distinct on (cik) * from px order by cik, last_d desc, greatest(adv_a,adv_b) desc nulls last),
  m as (select *, shares_at(id, cik, rd) sh0 from one),
  m0 as (select id, cik, close, last_d,
          case when adv_b/(close*sh0) > 1 and adv_a/(close*sh0) <= 1 then adv_a else coalesce(adv_b, adv_a) end adv, sh0
         from m where sh0>0 and close>0),
  m1 as (select id, cik, close, adv, last_d,
       case when adv > close*sh0 then sh0*1000
            when adv < close*sh0*1e-4 or close*sh0 > 3e11 then sh0/1000
            else sh0 end shares from m0 where adv > 0),
  m1f as (select m1.id, m1.cik, m1.close, m1.adv, m1.last_d, coalesce(ms.mcap/m1.close, m1.shares*coalesce(fx.factor,1)) shares from m1 left join ms_mcap_fix fx on fx.year=p_year and fx.symbol_id=m1.id left join ms_mcap_set ms on ms.year=p_year and ms.symbol_id=m1.id and ms.aktif where not exists (select 1 from ms_exclude_y e where e.year=p_year and e.symbol_id=m1.id)),
  m2 as (select *, close*shares mcap from m1f where adv/(close*shares) between 1e-5 and 1 and close*shares < 3e11),
  ms as (select id, row_number() over (order by mcap desc) rk from m2 where close>5 and adv>=1e6),
  top as (select id, rk from ms where rk<=2800),
  mi as (select id, (select count(*) from top) + row_number() over (order by mcap desc) rk from m2 where adv>=2.5e5 and mcap < 3e8 and id not in (select id from top))
  insert into universe_ms2(year, rank_date, symbol_id, cik, close, shares, mcap, adv, tier, rk)
  select p_year, rd, m2.id, m2.cik, m2.close, m2.shares, m2.mcap, m2.adv,
    case when t.rk is not null and t.rk<=800 then 'mid' when t.rk is not null then 'small' else 'micro' end, coalesce(t.rk, mi.rk)
  from m2 left join top t on t.id=m2.id left join mi on mi.id=m2.id
  where t.id is not null or mi.rk <= (select count(*) from top) + 2000;
  get diagnostics n=row_count; return n;
end $_$;


--
-- Name: rank_tick(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.rank_tick() RETURNS integer
    LANGUAGE plpgsql
    AS $$
declare r record; k int;
begin
  select year into r from rank_q where not done order by year limit 1 for update skip locked;
  if r.year is null then perform cron.unschedule(jobname) from cron.job where jobname like 'rank-q%'; return 0; end if;
  begin k := rank_ms2(r.year); update rank_q set done=true, n=k where year=r.year;
  exception when others then update rank_q set done=true, err=left(sqlerrm,200) where year=r.year; end;
  return 1;
end $$;


--
-- Name: refresh_symbol_dates(bigint[]); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.refresh_symbol_dates(p_ids bigint[]) RETURNS void
    LANGUAGE sql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
  update symbols s set first_date = x.f, last_date = x.l
  from (select symbol_id, min(date) f, max(date) l from daily_bars where symbol_id = any(p_ids) group by 1) x
  where s.id = x.symbol_id;
$$;


--
-- Name: rls_auto_enable(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.rls_auto_enable() RETURNS event_trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'pg_catalog'
    AS $$
DECLARE
  cmd record;
  tbl name;
BEGIN
  FOR cmd IN
    SELECT *
    FROM pg_event_trigger_ddl_commands()
    WHERE command_tag IN ('CREATE TABLE', 'CREATE TABLE AS', 'SELECT INTO')
      AND object_type IN ('table','partitioned table')
  LOOP
     IF cmd.schema_name IS NOT NULL AND cmd.schema_name IN ('public') AND cmd.schema_name NOT IN ('pg_catalog','information_schema') AND cmd.schema_name NOT LIKE 'pg_toast%' AND cmd.schema_name NOT LIKE 'pg_temp%' THEN
      BEGIN
        SELECT c.relname INTO tbl FROM pg_catalog.pg_class c WHERE c.oid = cmd.objid;
        EXECUTE format('alter table if exists %I.%I enable row level security', cmd.schema_name, tbl);
        RAISE LOG 'rls_auto_enable: enabled RLS on %', cmd.object_identity;
      EXCEPTION
        WHEN OTHERS THEN
          RAISE LOG 'rls_auto_enable: failed to enable RLS on %', cmd.object_identity;
      END;
     ELSE
        RAISE LOG 'rls_auto_enable: skip % (either system schema or not in enforced list: %.)', cmd.object_identity, cmd.schema_name;
     END IF;
  END LOOP;
END;
$$;


--
-- Name: run_jobs_tick(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.run_jobs_tick() RETURNS bigint
    LANGUAGE sql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
  select net.http_post('https://tradelabb.lovable.app/api/public/run-jobs', '{}'::jsonb,
    headers:=jsonb_build_object('Content-Type','application/json','Authorization','Bearer '||(select value from runner_settings where key='runner_token')),
    timeout_milliseconds:=60000) $$;


--
-- Name: rv_av_parse(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.rv_av_parse() RETURNS integer
    LANGUAGE plpgsql
    AS $$
declare n int;
begin
  update rv_av a set av_adv = s.adv, av_n = s.n from (
    select a2.symbol_id, a2.year, avg(l.c*l.v) adv, count(*) n from rv_av a2
    join net._http_response h on h.id=a2.req and h.status_code=200
    join rv_chk r on r.symbol_id=a2.symbol_id and r.year=a2.year
    cross join lateral (select split_part(x,',',1)::date d, split_part(x,',',5)::float8 c, split_part(x,',',6)::float8 v
        from unnest(string_to_array(replace(h.content, E'\r',''), E'\n')) x where x ~ '^\d{4}-\d\d-\d\d,') l0
    cross join lateral (select l0.*) l
    where l.d <= r.rank_date and l.d > r.rank_date - 40
      and l.d in (select z.date from daily_bars z where z.symbol_id=a2.symbol_id and z.date<=r.rank_date and z.date>r.rank_date-40 order by z.date desc limit 20)
    group by a2.symbol_id, a2.year) s
  where a.symbol_id=s.symbol_id and a.year=s.year and a.av_adv is null;
  get diagnostics n=row_count; return n;
end $$;


--
-- Name: rv_av_tick(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.rv_av_tick() RETURNS void
    LANGUAGE plpgsql
    AS $$
declare r record; k text;
begin
  select value into k from runner_settings where key='av_key';
  select * into r from rv_av where req is null order by symbol_id, year limit 1 for update skip locked;
  if not found then perform cron.unschedule('rv-av'); return; end if;
  update rv_av set req = net.http_get(format('https://www.alphavantage.co/query?function=TIME_SERIES_DAILY&symbol=%s&outputsize=full&datatype=csv&apikey=%s', r.code, k), timeout_milliseconds := 60000) where symbol_id=r.symbol_id and year=r.year;
end $$;


--
-- Name: rv_build(text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.rv_build(p_tier text) RETURNS void
    LANGUAGE plpgsql
    SET statement_timeout TO '0'
    AS $$
declare r record; n int; lim int; h int; kd text; x int;
begin
 delete from orb_tr where tier=p_tier and kind in ('r2','r1','ru');
 for r in
  select c.id, c.d0, c.symbol_id, c.gap, c.rvol, u.cikis, b.ds
  from rv_ev c join pead_ev e on e.id=c.id join universe_ms2 u on u.year=e.year and u.symbol_id=e.symbol_id
  cross join lateral (select array_agg(date order by date) ds from (select date from daily_bars x where x.symbol_id=c.symbol_id and x.date>=c.d0 and x.date<=c.d0+150 and x.close>0 and x.adj_close>0 order by date limit 70) z) b
  where c.tier=p_tier and c.d0>='2013-07-01' and c.nprev>=2 and c.rvol is not null
    and not exists (select 1 from ms_exclude_y m where m.year=e.year and m.symbol_id=e.symbol_id)
 loop
  n := coalesce(array_length(r.ds,1),0);
  if n < 4 or r.ds[1] <> r.d0 then continue; end if;
  lim := n; if r.cikis is not null then lim := coalesce((select max(i) from generate_subscripts(r.ds,1) i where r.ds[i]<=r.cikis),0); end if;
  if lim < 4 then continue; end if;
  foreach kd in array array['ru','r2','r1'] loop
   if kd='r2' and not (r.gap>0 and r.rvol>=2) then continue; end if;
   if kd='r1' and not (r.gap>0 and r.rvol<2) then continue; end if;
   foreach h in array array[20,60] loop
    x := least(3+h, lim);
    insert into orb_tr values (p_tier, r.id, r.symbol_id, 'L', kd, h, r.ds[3], r.ds[x], false);
   end loop;
  end loop;
 end loop;
end $$;


--
-- Name: rv_scan(integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.rv_scan(p_year integer) RETURNS void
    LANGUAGE plpgsql
    SET statement_timeout TO '0'
    AS $$
declare nd date;
begin
  select min(rank_date) into nd from universe_ms2 where year = p_year + 1;
  create temp table _b on commit drop as
    select b.symbol_id, b.date, u.tier, u.rank_date, b.close,
      b.adj_close / nullif(lag(b.adj_close) over w,0) - 1 r,
      b.volume*coalesce(b.vol_factor,1) v,
      b.volume*coalesce(b.vol_factor,1) / nullif(avg(b.volume*coalesce(b.vol_factor,1)) over (partition by b.symbol_id order by b.date rows between 20 preceding and 1 preceding),0) vr
    from universe_ms2 u join daily_bars b on b.symbol_id=u.symbol_id and b.date > u.rank_date - 40 and b.date <= least(coalesce(nd, u.rank_date+400), coalesce(u.cikis, '9999-12-31'))
    where u.year = p_year
    window w as (partition by b.symbol_id order by b.date);
  insert into rv_spk select symbol_id, date, tier, p_year, r, vr, v, close from _b where date > rank_date and vr > 50 and abs(r) < 0.05 on conflict do nothing;
  insert into rv_zero select p_year, symbol_id, min(tier), count(*), count(*) filter (where v=0 or v is null), count(*) filter (where (v=0 or v is null) and abs(r) > 0.001)
    from _b where date > rank_date group by symbol_id on conflict do nothing;
end $$;


--
-- Name: rv_scan2(integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.rv_scan2(p_year integer) RETURNS void
    LANGUAGE plpgsql
    SET statement_timeout TO '0'
    AS $$
declare nd date;
begin
  select min(rank_date) into nd from universe_ms2 where year = p_year + 1;
  create temp table _b on commit drop as
    select b.symbol_id, b.date, u.tier, u.rank_date, b.close,
      b.adj_close / nullif(lag(b.adj_close) over w,0) - 1 r,
      b.volume*coalesce(b.vol_factor,1) v,
      b.volume*coalesce(b.vol_factor,1) / nullif(avg(b.volume*coalesce(b.vol_factor,1)) over (partition by b.symbol_id order by b.date rows between 20 preceding and 1 preceding),0) vr
    from universe_ms2 u join daily_bars b on b.symbol_id=u.symbol_id and b.date > u.rank_date - 40 and b.date <= least(coalesce(nd, u.rank_date+400), coalesce(u.cikis, '9999-12-31'))
    where u.year = p_year
    window w as (partition by b.symbol_id order by b.date);
  insert into rv_spk2 select symbol_id, date, tier, p_year, r, vr, v, close from _b where date > rank_date and vr > 50 and abs(r) < 0.05 on conflict do nothing;
  insert into rv_zero2 select p_year, symbol_id, min(tier), count(*), count(*) filter (where v=0 or v is null), count(*) filter (where (v=0 or v is null) and abs(r) > 0.001)
    from _b where date > rank_date group by symbol_id on conflict do nothing;
end $$;


--
-- Name: rv_sim(double precision, double precision); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.rv_sim(p_mult double precision, p_cost double precision) RETURNS void
    LANGUAGE plpgsql
    SET statement_timeout TO '0'
    AS $$
declare d date; cash float8 := 1; eqv float8; c record; sz float8; n int; b record; hc float8 := p_cost/2; key text := 'micro_L_s'||p_mult||'_60_'||p_cost;
begin
 drop table if exists opos; create temp table opos(tid bigint, symbol_id bigint, exit_date date, psz float8, pin float8, px float8) on commit drop;
 delete from orb_eq where k=key;
 for d in select date from daily_bars where symbol_id=69834 and date between '2013-07-01' and '2026-11-14' order by date loop
   select count(*), coalesce(sum(greatest(0, psz*(px/pin))),0) into n, eqv from opos;
   eqv := eqv + cash;
   for c in select t.id, t.symbol_id, t.exit_date, case when r.nprev>=2 and r.rvol>=2 then p_mult else 1 end w
            from orb_tr t left join rv_ev r on r.id=t.id where t.tier='micro' and t.dir='L' and t.kind='t0' and t.hold=60 and t.entry_date=d order by md5(t.id::text) loop
     exit when n>=30;
     sz := least(eqv*c.w/30, cash); exit when sz<=1e-9;
     select open, close, adj_close into b from daily_bars where symbol_id=c.symbol_id and date=d;
     continue when b.open is null or b.open<=0 or b.close<=0;
     insert into opos values (c.id, c.symbol_id, c.exit_date, sz*(1-hc), b.open*b.adj_close/b.close, b.open*b.adj_close/b.close);
     cash := cash - sz; n := n+1;
   end loop;
   update opos p set px = x.adj_close from daily_bars x where x.symbol_id=p.symbol_id and x.date=d and x.adj_close>0;
   select coalesce(sum(greatest(0, psz*(px/pin))),0) into eqv from opos where exit_date<=d;
   cash := cash + eqv*(1-hc); delete from opos where exit_date<=d;
   select count(*), coalesce(sum(greatest(0, psz*(px/pin))),0) into n, eqv from opos;
   insert into orb_eq values (key, d, cash+eqv, eqv/nullif(cash+eqv,0), n);
 end loop;
end $$;


--
-- Name: rv_spk_av_tick(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.rv_spk_av_tick() RETURNS void
    LANGUAGE plpgsql
    AS $$
declare r record; k text;
begin
  select value into k from runner_settings where key='av_key';
  select * into r from rv_spk_av where req is null limit 1 for update skip locked;
  if not found then perform cron.unschedule('rv-spk-av'); return; end if;
  update rv_spk_av set req = net.http_get(format('https://www.alphavantage.co/query?function=TIME_SERIES_DAILY&symbol=%s&outputsize=full&datatype=csv&apikey=%s', r.code, k), timeout_milliseconds := 60000) where symbol_id=r.symbol_id and date=r.date;
end $$;


--
-- Name: rv_tab(text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.rv_tab(p_tier text) RETURNS jsonb
    LANGUAGE sql
    AS $$
 select jsonb_build_object('tables', jsonb_agg(jsonb_build_object('title', case p when 'ana' then 'Tem 2013–2019 (ana dönem)' else '2020–Kas 2026 (kontrol dönemi)' end,
  'cols', jsonb_build_array('Seri','Yıllık getiri (Sharpe)','Max düşüş','Yatırımda'), 'rows', rows) order by p))
 from (select p, jsonb_agg(jsonb_build_array(
   case when k like '%_r2_60_%' then 'Gap↑ + RVOL ≥ 2, 60 gün' when k like '%_r2_20_%' then 'Gap↑ + RVOL ≥ 2, 20 gün'
        when k like '%_r1_60_%' then 'Gap↑ + RVOL < 2, 60 gün' when k like '%_r1_20_%' then 'Gap↑ + RVOL < 2, 20 gün'
        when k like '%_ru_60_%' then 'Filtresiz, 60 gün' when k like '%_ru_20_%' then 'Filtresiz, 20 gün' else k end,
   '%'||replace(yillik::text,'.',',')||' ('||replace(round(sharpe,2)::text,'.',',')||')', '%'||replace(maxdd::text,'.',','), '%'||yatirim)
   order by case when k like '%_r2_60%' then 1 when k like '%_r2_20%' then 2 when k like '%_r1_60%' then 3 when k like '%_r1_20%' then 4 when k like '%_ru_60%' then 5 when k like '%_ru_20%' then 6 when k='IWM' then 7 else 8 end) rows
  from orb_metrics(p_tier||'_L_r') group by p) z $$;


--
-- Name: rv_tick(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.rv_tick() RETURNS void
    LANGUAGE plpgsql
    SET statement_timeout TO '0'
    AS $$
declare y int;
begin
  select year into y from rv_q where not done order by year limit 1 for update skip locked;
  if not found then perform cron.unschedule('rv-scan'); return; end if;
  begin perform rv_scan(y); update rv_q set done=true, err=null where year=y;
  exception when others then update rv_q set done=true, err=sqlerrm where year=y; end;
end $$;


--
-- Name: rv_tick2(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.rv_tick2() RETURNS void
    LANGUAGE plpgsql
    SET statement_timeout TO '0'
    AS $$
declare y int;
begin
  select year into y from rv_q2 where not done order by year limit 1 for update skip locked;
  if not found then perform cron.unschedule('rv-scan2'); return; end if;
  begin perform rv_scan2(y); update rv_q2 set done=true, err=null where year=y;
  exception when others then update rv_q2 set done=true, err=sqlerrm where year=y; end;
end $$;


--
-- Name: sb_baslat(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.sb_baslat() RETURNS integer
    LANGUAGE plpgsql
    AS $$
-- 11 Aralık 2026: EODHD EOD+Intraday paketinde fundamentals yok (403) → BIST piyasa değeri EODHD'den çekilmez; yalnız ABD (Sharadar) kuyruğa girer.
declare v_n int;
begin
  insert into public.sirket_bilgi_istek(pazar,code,durum,deneme) values('US','*','bekliyor',0)
  on conflict (pazar,code) do update set durum='bekliyor', deneme=0, hata=null, req=null;
  get diagnostics v_n = row_count; return v_n;
end $$;


--
-- Name: sb_collect(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.sb_collect() RETURNS jsonb
    LANGUAGE plpgsql
    AS $_$
-- Yalnız piyasa_degeri yenilenir (ABD: Sharadar daily, milyon $ → $; TR: EODHD fundamentals, TL). Ad/sektör/endüstri DOKUNULMAZ (Efe'nin elle düzeltmeleri var).
declare r record; v_us int := 0; v_tr int := 0; v_hata int := 0; v_n int; v_mc numeric; v_kalan int;
begin
  for r in select i.*, h.status_code st, h.content c, h.error_msg em from public.sirket_bilgi_istek i
           join net._http_response h on h.id=i.req and h.created >= i.at - interval '2 minutes' where i.durum='gonderildi' loop
    if r.pazar='US' then
      if r.st = 200 and r.c like 'ticker,date,marketcap%' then
        with d as (select split_part(l,',',1) ticker, nullif(split_part(l,',',3),'')::numeric*1e6 mc from regexp_split_to_table(r.c, E'\n') l where l ~ '^[A-Z]' and l not like 'ticker,%'),
        m as (select s.code, d.mc from public.sirket_bilgi s
              join lateral (select ticker from public.sh_tickers2 t where t.permaticker=s.permaticker order by (not isdelisted) desc limit 1) t on true
              join d on d.ticker=t.ticker where s.pazar='US' and d.mc > 0)
        select count(*) into v_n from m;
        if v_n < 3000 then
          update public.sirket_bilgi_istek set durum='hata', hata='eşleşen '||v_n||' (<3000), yazılmadı' where pazar='US' and code='*'; v_hata := v_hata+1; continue;
        end if;
        with d as (select split_part(l,',',1) ticker, nullif(split_part(l,',',3),'')::numeric*1e6 mc from regexp_split_to_table(r.c, E'\n') l where l ~ '^[A-Z]' and l not like 'ticker,%'),
        m as (select s.code, d.mc from public.sirket_bilgi s
              join lateral (select ticker from public.sh_tickers2 t where t.permaticker=s.permaticker order by (not isdelisted) desc limit 1) t on true
              join d on d.ticker=t.ticker where s.pazar='US' and d.mc > 0)
        update public.sirket_bilgi s set piyasa_degeri=m.mc, guncelleme=now() from m where s.pazar='US' and s.code=m.code;
        get diagnostics v_us = row_count;
        -- 16 Aralık 2026: IPO listesi (ATHunter) için aynı yanıttan ipo.piyasa_degeri
        with d as (select split_part(l,',',1) ticker, nullif(split_part(l,',',3),'')::numeric*1e6 mc from regexp_split_to_table(r.c, E'\n') l where l ~ '^[A-Z]' and l not like 'ticker,%'),
        m as (select i.anahtar, d.mc from public.ipo i
              join lateral (select ticker from public.sh_tickers2 t where t.permaticker=i.anahtar order by (not isdelisted) desc limit 1) t on true
              join d on d.ticker=t.ticker where i.pazar='US' and d.mc > 0)
        update public.ipo i set piyasa_degeri=m.mc, pd_tarihi=current_date from m where i.pazar='US' and i.anahtar=m.anahtar;
        update public.sirket_bilgi_istek set durum='bitti', hata=null where pazar='US' and code='*';
        insert into public.veri_log(at,kapsam,sorun,kanit,islem,gerekce,durum) values(now(),'sirket_bilgi','Haftalık piyasa değeri yenileme (ABD)',jsonb_build_object('guncellenen',v_us),'piyasa_degeri ← Sharadar daily','gece işi','tamam');
      else
        update public.sirket_bilgi_istek set durum=case when r.deneme>=3 then 'hata' else 'bekliyor' end, hata=coalesce(r.st::text,'')||' '||left(coalesce(r.em,r.c,''),120) where pazar='US' and code='*'; v_hata := v_hata+1;
      end if;
    else
      if r.st = 200 and r.c ~ '^[0-9]+(\.[0-9]+)?$' and r.c::numeric > 0 then
        update public.sirket_bilgi set piyasa_degeri=r.c::numeric, guncelleme=now() where pazar='TR' and code=r.code;
        update public.sirket_bilgi_istek set durum='bitti', hata=null where pazar='TR' and code=r.code; v_tr := v_tr+1;
      else
        update public.sirket_bilgi_istek set durum=case when r.deneme>=3 or r.st in (200,404) then 'hata' else 'bekliyor' end, hata=coalesce(r.st::text,'')||' '||left(coalesce(r.em,r.c,''),120) where pazar='TR' and code=r.code; v_hata := v_hata+1;
      end if;
    end if;
  end loop;
  select count(*) into v_kalan from public.sirket_bilgi_istek where pazar='TR' and durum in ('bekliyor','gonderildi');
  if v_tr > 0 and v_kalan = 0 then
    insert into public.veri_log(at,kapsam,sorun,kanit,islem,gerekce,durum)
    select now(),'sirket_bilgi','Haftalık piyasa değeri yenileme (BIST)',jsonb_build_object('bitti',count(*) filter(where durum='bitti'),'hata',count(*) filter(where durum='hata')),'piyasa_degeri ← EODHD fundamentals','gece işi','tamam' from public.sirket_bilgi_istek where pazar='TR';
  end if;
  return jsonb_build_object('us',v_us,'tr',v_tr,'sorun',v_hata,'tr_kalan',v_kalan);
end $_$;


--
-- Name: sb_fire(integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.sb_fire(p_n integer DEFAULT 250) RETURNS integer
    LANGUAGE plpgsql
    AS $$
declare r record; v_e text; v_s text; v_id bigint; v_n int := 0;
begin
  select value into v_e from public.runner_settings where key='eodhd_api_key';
  select value into v_s from public.runner_settings where key='sharadar_key';
  for r in select pazar, code from public.sirket_bilgi_istek where durum='bekliyor' order by pazar desc, code limit p_n for update skip locked loop
    if r.pazar='US' then
      v_id := net.http_get('https://api.sharadar.com/v1.0/data/daily?date='||(select max(date) from public.sh_sep where date > current_date-10)||'&fields=ticker,date,marketcap&limit=10000&api_key='||v_s, timeout_milliseconds := 120000);
    else
      v_id := net.http_get('https://eodhd.com/api/fundamentals/'||r.code||'.IS?filter=Highlights::MarketCapitalization&fmt=json&api_token='||v_e, timeout_milliseconds := 60000);
    end if;
    update public.sirket_bilgi_istek set req=v_id, at=now(), durum='gonderildi', deneme=deneme+1 where pazar=r.pazar and code=r.code;
    v_n := v_n+1;
  end loop;
  return v_n;
end $$;


--
-- Name: sec3_tear(text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.sec3_tear(p_side text) RETURNS jsonb
    LANGUAGE sql
    AS $$
with q as (select rm, exp(sum(ln(1+s)) over (order by rm)) eq, exp(sum(ln(1+b)) over (order by rm)) beq from sec3_m where side=p_side),
d as (select *, eq/max(eq) over (order by rm)-1 dd, beq/max(beq) over (order by rm)-1 bdd from q)
select jsonb_build_object('x', jsonb_agg(to_char(rm,'YYYY-MM') order by rm), 'eq', jsonb_agg(round(eq::numeric,4) order by rm), 'beq', jsonb_agg(round(beq::numeric,4) order by rm),
 'dd', jsonb_agg(round(dd::numeric,4) order by rm), 'bdd', jsonb_agg(round(bdd::numeric,4) order by rm)) from d $$;


--
-- Name: sec8_tick(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.sec8_tick() RETURNS void
    LANGUAGE plpgsql
    SET statement_timeout TO '0'
    AS $$
declare ua text := (select value from runner_settings where key='sec_ua'); r record; j jsonb; a jsonb;
begin
 for r in select q.url, q.cik, q.req, q.tries, h.status_code, h.content from sec8_q q join net._http_response h on h.id=q.req where not q.done loop
  if r.status_code=200 and r.content ~ '^\s*\{' then
   j := r.content::jsonb;
   a := coalesce(j->'filings'->'recent', j);
   insert into sec8k(cik,accession,form,filing_date,acc_time,items)
   select r.cik, x.v, a->'form'->>(x.i-1)::int, (a->'filingDate'->>(x.i-1)::int)::date,
     (a->'acceptanceDateTime'->>(x.i-1)::int)::timestamptz, a->'items'->>(x.i-1)::int
   from jsonb_array_elements_text(a->'accessionNumber') with ordinality x(v,i)
   where a->'form'->>(x.i-1)::int in ('8-K','8-K/A') and a->'items'->>(x.i-1)::int like '%2.02%'
     and (a->'filingDate'->>(x.i-1)::int)::date >= '2012-06-01'
   on conflict do nothing;
   if j ? 'filings' then
     insert into sec8_q(url,cik) select 'https://data.sec.gov/submissions/'||(f->>'name'), r.cik
     from jsonb_array_elements(j->'filings'->'files') f where (f->>'filingTo')::date >= '2012-06-01' on conflict do nothing;
   end if;
   update sec8_q set status=200, done=true where url=r.url;
  elsif (r.status_code=429 or r.status_code>=500) and r.tries<5 then
   update sec8_q set req=null, tries=tries+1 where url=r.url;
  else
   update sec8_q set status=r.status_code, done=true where url=r.url;
  end if;
 end loop;
 update sec8_q q set req = net.http_get(q.url, headers:=jsonb_build_object('User-Agent',ua), timeout_milliseconds:=60000)
  where q.url in (select url from sec8_q where req is null and not done limit 3);
end $$;


--
-- Name: sec_cc_tick(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.sec_cc_tick() RETURNS integer
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare n int;
begin
  -- SEC hız sınırı: 10 sn'de 5 istek; 429 ya da yanıtsız kalanları tekrar gönderir (2026-11-11)
  update sec_cc_req q set req_id = net.http_get('https://data.sec.gov/api/xbrl/companyconcept/CIK'||q.cik||'/dei/EntityCommonStockSharesOutstanding.json',
     headers:='{"User-Agent":"<GIZLI>"}'::jsonb, timeout_milliseconds:=30000)
  where q.cik in (select q2.cik from sec_cc_req q2 left join net._http_response r on r.id=q2.req_id
                  where q2.req_id is null or r.status_code=429 or (r.id is null and q2.req_id < (select coalesce(max(id),0)-50 from net._http_response)) limit 5);
  get diagnostics n = row_count;
  insert into sec_cc_shares select q.cik, (u->>'end')::date, (u->>'val')::numeric, u->>'form', (u->>'filed')::date
   from sec_cc_req q join net._http_response r on r.id=q.req_id and r.status_code=200, jsonb_array_elements(r.content::jsonb->'units'->'shares') u
   where not q.done on conflict do nothing;
  update sec_cc_req q set done=true from net._http_response r where r.id=q.req_id and r.status_code in (200,404) and not q.done;
  if n = 0 and not exists (select 1 from sec_cc_req where not done) then perform cron.unschedule('sec-cc'); end if;
  return n;
end $$;


--
-- Name: sec_cf_tick(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.sec_cf_tick() RETURNS integer
    LANGUAGE plpgsql
    AS $$
declare n int; r record;
begin
  -- SEC companyfacts (Efe, 2026-11-11): yalnız 2 alan saklanır; 5 sn'de 5 istek
  for r in select q.cik, x.status_code sc, case when x.status_code=200 then x.content::jsonb end j
           from sec_cf_q q join net._http_response x on x.id=q.rid where not q.done and x.status_code in (200,404) loop
    if r.j is not null then
      insert into sec_cc_shares(cik,d,shares,form,filed)
        select lpad(r.cik::text,10,'0'), (e->>'end')::date, (e->>'val')::numeric, e->>'form', (e->>'filed')::date
        from jsonb_array_elements(r.j->'facts'->'dei'->'EntityCommonStockSharesOutstanding'->'units'->'shares') e
        on conflict do nothing;
      insert into sec_wa_shares(cik,d,shares,form,filed,fy,fp)
        select lpad(r.cik::text,10,'0'), (e->>'end')::date, (e->>'val')::numeric, e->>'form', (e->>'filed')::date, e->>'fy', e->>'fp'
        from jsonb_array_elements(r.j->'facts'->'us-gaap'->'WeightedAverageNumberOfSharesOutstandingBasic'->'units'->'shares') e
        on conflict do nothing;
    end if;
    update sec_cf_q set done=true, status=r.sc,
      n_cc=coalesce(jsonb_array_length(r.j->'facts'->'dei'->'EntityCommonStockSharesOutstanding'->'units'->'shares'),0),
      n_wa=coalesce(jsonb_array_length(r.j->'facts'->'us-gaap'->'WeightedAverageNumberOfSharesOutstandingBasic'->'units'->'shares'),0)
     where cik=r.cik;
  end loop;
  update sec_cf_q q set rid = net.http_get('https://data.sec.gov/api/xbrl/companyfacts/CIK'||lpad(q.cik::text,10,'0')||'.json',
     headers:='{"User-Agent":"<GIZLI>"}'::jsonb, timeout_milliseconds:=60000)
  where q.cik in (select q2.cik from sec_cf_q q2 left join net._http_response x on x.id=q2.rid
     where not q2.done and (q2.rid is null or x.status_code in (429,500,502,503) or (x.id is null and q2.rid < (select coalesce(max(id),0)-50 from net._http_response))) limit 10);
  get diagnostics n = row_count;
  if n = 0 and not exists (select 1 from sec_cf_q where not done) then perform cron.unschedule('sec-cf'); end if;
  return n;
end $$;


--
-- Name: sec_clean(text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.sec_clean(h text) RETURNS text
    LANGUAGE sql IMMUTABLE
    AS $$
 select btrim(regexp_replace(replace(replace(replace(replace(replace(replace(replace(regexp_replace(regexp_replace(h,'<(script|style)[^>]*>.*?</\1>','','gis'),'<[^>]+>',' ','g'),'&#160;',' '),'&nbsp;',' '),'&#8217;',''''),'&#8220;','"'),'&#8221;','"'),'&amp;','&'),'&#8212;','—'),'\s+',' ','g'))
$$;


--
-- Name: sec_doc_step(integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.sec_doc_step(n integer DEFAULT 8) RETURNS integer
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $_$
declare k int;
begin
  create temp table if not exists _fin on commit drop as select q.*, r.status_code sc, r.content c from sec_qreq q join net._http_response r on r.id=q.rid with no data;
  insert into _fin select q.*, r.status_code, r.content from sec_qreq q join net._http_response r on r.id=q.rid;
  -- main
  update sec_doc d set main_done=true, main_txt = (select left(substr(t, coalesce(nullif(p,0),1)), 3000) from (select sec_clean(f.c) t) a cross join lateral (select greatest(position('Emerging growth company' in a.t),1) e) b cross join lateral (select e + coalesce(nullif(position('Item' in substr(a.t,e)),0),1) - 1 p) c2)
   from _fin f where f.kind='main' and f.sc=200 and d.acc=f.acc;
  -- idx
  update sec_doc d set idx_done=true, ex_name = (select x->>'name' from jsonb_array_elements(case when left(f.c,1)='{' then f.c::jsonb->'directory'->'item' else '[]'::jsonb end) x
      where x->>'name' ~* 'ex-?_?99[-_.]?0?1([^0-9]|$)' and x->>'name' ~* '\.html?$' order by x->>'name' limit 1)
   from _fin f where f.kind='idx' and f.sc=200 and d.acc=f.acc;
  insert into sec_q(acc,kind,url) select d.acc,'ex','https://www.sec.gov/Archives/edgar/data/'||d.cik||'/'||replace(d.acc,'-','')||'/'||d.ex_name
   from sec_doc d join _fin f on f.acc=d.acc and f.kind='idx' and f.sc=200 where d.ex_name is not null;
  -- ex
  update sec_doc d set ex_done=true, ex_txt=left(sec_clean(f.c),2500) from _fin f where f.kind='ex' and f.sc=200 and d.acc=f.acc;
  -- kalıcı hata: işaretle
  update sec_doc d set main_done = main_done or f.kind='main', idx_done = idx_done or f.kind='idx', ex_done = ex_done or f.kind='ex'
   from _fin f where d.acc=f.acc and f.sc is not null and f.sc not in (200,429,403,503);
  -- geçici hata: tekrar kuyruğa
  insert into sec_q(acc,kind,url,tries) select acc,kind,url,tries+1 from _fin where (sc is null or sc in (429,403,503)) and tries<3;
  delete from net._http_response r using _fin f where r.id=f.rid;
  delete from sec_qreq q using _fin f where q.rid=f.rid;
  with nx as (delete from sec_q where id in (select id from sec_q order by id limit n) returning *)
  insert into sec_qreq select id, acc, kind, url, tries, net.http_get(url:=url, headers:=jsonb_build_object('User-Agent','TradeLab Efe Cetinel efe.cetinel@gmail.com'), timeout_milliseconds:=20000) from nx;
  select count(*) into k from sec_q; return k + (select count(*) from sec_qreq);
end $_$;


--
-- Name: sec_ev_tick(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.sec_ev_tick() RETURNS void
    LANGUAGE plpgsql
    SET statement_timeout TO '0'
    AS $$
declare ua text := (select value from runner_settings where key='sec_ua'); r record; j jsonb;
begin
 for r in select q.cik, q.req, h.status_code, h.content from sec_ev_q q join net._http_response h on h.id=q.req where not q.done loop
  if r.status_code=200 and r.content ~ '^\s*\{' then
   j := r.content::jsonb -> 'filings';
   insert into sec_ev_f(cik, accession, form, filing_date, acc_time, items, descr)
   select r.cik, a.v, j->'recent'->'form'->>(a.i-1)::int, (j->'recent'->'filingDate'->>(a.i-1)::int)::date,
    (j->'recent'->'acceptanceDateTime'->>(a.i-1)::int)::timestamptz, j->'recent'->'items'->>(a.i-1)::int, j->'recent'->'primaryDocDescription'->>(a.i-1)::int
   from jsonb_array_elements_text(j->'recent'->'accessionNumber') with ordinality a(v,i)
   where (j->'recent'->'filingDate'->>(a.i-1)::int)::date >= '2018-12-01'
   on conflict do nothing;
   update sec_ev_q set status=200, done=true, extra_pages=jsonb_array_length(j->'files') where cik=r.cik;
  elsif (r.status_code=429 or r.status_code>=500) and (select tries from sec_ev_q where cik=r.cik)<5 then
   update sec_ev_q set req=null, tries=tries+1 where cik=r.cik;
  else
   update sec_ev_q set status=r.status_code, done=true where cik=r.cik;
  end if;
  delete from net._http_response where id=r.req;
 end loop;
 update sec_ev_q q set req = net.http_get('https://data.sec.gov/submissions/CIK'||lpad(q.cik::text,10,'0')||'.json', headers:=jsonb_build_object('User-Agent',ua))
  where q.cik in (select cik from sec_ev_q where req is null limit 3);
 if not exists (select 1 from sec_ev_q where not done) then perform cron.unschedule('sec-ev'); end if;
end $$;


--
-- Name: sec_fill(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.sec_fill() RETURNS integer
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare n int;
begin
  perform set_config('statement_timeout','0',true);
  update fin_q q set filing_date = m.fd, filing_src = 'sec'
  from (select q2.symbol_id, q2.freq, q2.period, min(s.filing_date) fd
        from fin_q q2 join fund_snapshot f on f.symbol_id=q2.symbol_id
        join sec_filings s on s.cik=f.cik and s.report_date between q2.period-10 and q2.period+10
          and (q2.freq='q' or s.form like '10-K%')
        where q2.filing_date is null group by 1,2,3) m
  where q.symbol_id=m.symbol_id and q.freq=m.freq and q.period=m.period;
  get diagnostics n = row_count; return n;
end $$;


--
-- Name: sec_parse(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.sec_parse() RETURNS integer
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare r record; a jsonb; c jsonb; n int := 0;
begin
  for r in select q.id, q.cik, q.fname, h.status_code, h.content from sec_req q join net._http_response h on h.id=q.req_id where not q.parsed loop
    update sec_req set parsed=true, status=r.status_code where id=r.id;
    if r.status_code <> 200 then continue; end if;
    c := r.content::jsonb;
    a := coalesce(c->'filings'->'recent', c);
    insert into sec_filings(cik,form,filing_date,report_date)
    select r.cik, x.v, (a->'filingDate'->>(x.i-1)::int)::date, nullif(a->'reportDate'->>(x.i-1)::int,'')::date
    from jsonb_array_elements_text(a->'form') with ordinality x(v,i)
    where x.v in ('10-Q','10-K','10-K405','10-QT','10-KT') and nullif(a->'reportDate'->>(x.i-1)::int,'') is not null
    on conflict do nothing;
    if c ? 'filings' then
      insert into sec_req(cik,fname) select r.cik, f->>'name' from jsonb_array_elements(coalesce(c->'filings'->'files','[]')) f
      where (f->>'filingTo') >= '1999-01-01' on conflict do nothing;
    end if;
    n := n + 1;
  end loop;
  return n;
end $$;


--
-- Name: sec_probe_parse(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.sec_probe_parse() RETURNS void
    LANGUAGE plpgsql
    AS $$
begin
perform set_config('statement_timeout','0',true);
drop table if exists sec_probe_f;
create table sec_probe_f as
with j as materialized (select p.code, coalesce(r.content::jsonb->'filings'->'recent', r.content::jsonb) a from sec_probe p join net._http_response r on r.id=p.req_id),
f as materialized (select code, a->'form' fo, a->'filingDate' fd, a->'reportDate' rd from j)
select code, x.v form, (fd->>(x.i-1)::int)::date filing_date, nullif(rd->>(x.i-1)::int,'')::date report_date
from f, jsonb_array_elements_text(fo) with ordinality x(v,i)
where x.v in ('10-Q','10-K','10-K405','10-QT','10-KT');
end $$;


--
-- Name: sec_send(integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.sec_send(p_n integer DEFAULT 40) RETURNS integer
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $_$
declare n int;
begin
  insert into sec_req(cik,fname) select distinct cik, 'CIK'||cik||'.json' from fund_snapshot where cik ~ '^\d{10}$' on conflict do nothing;
  with t as (select id, cik, fname from sec_req where req_id is null order by id limit p_n)
  update sec_req r set req_id = net.http_get('https://data.sec.gov/submissions/'||t.fname,
      headers:='{"User-Agent":"<GIZLI>"}'::jsonb, timeout_milliseconds:=30000)
  from t where r.id=t.id;
  get diagnostics n = row_count; return n;
end $_$;


--
-- Name: sec_sic_step(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.sec_sic_step() RETURNS integer
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare k int;
begin
  insert into sec_sic(cik, sic, sic_desc, name, tickers, former)
  select q.cik, nullif(j->>'sic','')::int, j->>'sicDescription', j->>'name',
    array(select jsonb_array_elements_text(j->'tickers')), array(select x->>'name' from jsonb_array_elements(j->'formerNames') x)
  from sec_req q join net._http_response r on r.id=q.rid cross join lateral (select r.content::jsonb j) z
  where r.status_code=200 on conflict (cik) do nothing;
  delete from sec_req q using net._http_response r where r.id=q.rid and (r.status_code<>429 or exists (select 1 from sec_sic s where s.cik=q.cik));
  with f as (delete from sec_req q using net._http_response r where r.id=q.rid and r.status_code=429
             and q.cik = (select q2.cik from sec_req q2 join net._http_response r2 on r2.id=q2.rid where r2.status_code=429 order by r2.created limit 1) returning q.cik)
  insert into sec_req select net.http_get(url:='https://data.sec.gov/submissions/CIK'||lpad(cik::text,10,'0')||'.json', headers:=jsonb_build_object('User-Agent','TradeLab research efe.cetinel@gmail.com','Accept-Encoding','gzip, deflate')), cik from (select distinct cik from f) x;
  select count(*) into k from sec_req; return k;
end $$;


--
-- Name: sec_sub_step(integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.sec_sub_step(n integer DEFAULT 6) RETURNS integer
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare k int;
begin
  insert into sec_8k(cik, acc, form, filing_date, accept_ts, accept_raw, items, doc)
  with src as materialized (select q.cik, r.content from sec_sub_req q join net._http_response r on r.id=q.rid where r.status_code=200 and left(r.content,1)='{'),
  js as materialized (select cik, content::jsonb->'filings'->'recent' j from src)
  select cik, j->'accessionNumber'->>(i::int-1), f, (j->'filingDate'->>(i::int-1))::date,
    (j->'acceptanceDateTime'->>(i::int-1))::timestamptz, j->'acceptanceDateTime'->>(i::int-1), j->'items'->>(i::int-1), j->'primaryDocument'->>(i::int-1)
  from js cross join lateral jsonb_array_elements_text(j->'form') with ordinality t(f,i)
  where f in ('8-K') on conflict do nothing;
  insert into sec_sub_todo select q.cik from sec_sub_req q join net._http_response r on r.id=q.rid where coalesce(r.status_code,0)<>200 or left(r.content,1)<>'{' on conflict do nothing;
  delete from sec_sub_req q using net._http_response r where r.id=q.rid;
  with nx as (delete from sec_sub_todo where cik in (select cik from sec_sub_todo order by cik limit n) returning cik)
  insert into sec_sub_req select cik, net.http_get(url:='https://data.sec.gov/submissions/CIK'||lpad(cik::text,10,'0')||'.json', headers:=jsonb_build_object('User-Agent','TradeLab Efe Cetinel efe.cetinel@gmail.com')) from nx;
  select count(*) into k from sec_sub_todo; return k + (select count(*) from sec_sub_req);
end $$;


--
-- Name: sec_sub_tick(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.sec_sub_tick() RETURNS integer
    LANGUAGE plpgsql
    AS $$
declare n int;
begin
  -- SEC submissions (Efe, 2026-11-11): 5 sn'de 5 istek
  update sec_sub s set done=true, status=x.status_code, fetched_at=now(),
    name=j->>'name', entity_type=j->>'entityType', sic=nullif(j->>'sic','')::int, sic_desc=j->>'sicDescription',
    state_inc=j->>'stateOfIncorporation', tickers=(select array_agg(t) from jsonb_array_elements_text(j->'tickers') t), former=(select array_agg(f->>'name') from jsonb_array_elements(j->'formerNames') f), biz_country=j->'addresses'->'business'->>'stateOrCountry',
    forms=(select array_agg(distinct f) from jsonb_array_elements_text(j->'filings'->'recent'->'form') f),
    form_counts=(select jsonb_object_agg(f,c) from (select f, count(*) c from jsonb_array_elements_text(j->'filings'->'recent'->'form') f where f in ('10-K','10-Q','20-F','40-F','6-K','N-2','10-K405','N-CSR','S-1','F-1','8-K') group by f) z)
  from net._http_response x cross join lateral (select case when x.status_code=200 then x.content::jsonb end j) jj
  where x.id=s.rid and not s.done and x.status_code in (200,404);
  update sec_sub q set rid = net.http_get('https://data.sec.gov/submissions/CIK'||lpad(q.cik::text,10,'0')||'.json',
     headers:='{"User-Agent":"<GIZLI>"}'::jsonb, timeout_milliseconds:=30000)
  where q.cik in (select q2.cik from sec_sub q2 left join net._http_response r on r.id=q2.rid
     where not q2.done and (q2.rid is null or r.status_code in (429,500,502,503) or (r.id is null and q2.rid < (select coalesce(max(id),0)-50 from net._http_response))) limit 15);
  get diagnostics n = row_count;
  if n = 0 and not exists (select 1 from sec_sub where not done) then perform cron.unschedule('sec-sub'); end if;
  return n;
end $$;


--
-- Name: sec_tear(text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.sec_tear(p_side text) RETURNS jsonb
    LANGUAGE sql
    AS $$
with q as (select rm, exp(sum(ln(1+s)) over (order by rm)) eq, exp(sum(ln(1+b)) over (order by rm)) beq from sec_m where side=p_side),
d as (select *, eq/max(eq) over (order by rm)-1 dd, beq/max(beq) over (order by rm)-1 bdd from q)
select jsonb_build_object('x', jsonb_agg(to_char(rm,'YYYY-MM') order by rm), 'eq', jsonb_agg(round(eq::numeric,4) order by rm), 'beq', jsonb_agg(round(beq::numeric,4) order by rm),
 'dd', jsonb_agg(round(dd::numeric,4) order by rm), 'bdd', jsonb_agg(round(bdd::numeric,4) order by rm)) from d $$;


--
-- Name: sec_tick(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.sec_tick() RETURNS integer
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$ begin perform sec_parse(); return sec_send(40); end $$;


--
-- Name: sec_wa_tick(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.sec_wa_tick() RETURNS integer
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare n int;
begin
  -- İkinci SEC alanı: ağırlıklı ortalama hisse sayısı (us-gaap/WeightedAverageNumberOfSharesOutstandingBasic), 10 sn'de 5 istek (2026-11-11)
  update sec_wa_req q set req_id = net.http_get('https://data.sec.gov/api/xbrl/companyconcept/CIK'||q.cik||'/us-gaap/WeightedAverageNumberOfSharesOutstandingBasic.json',
     headers:='{"User-Agent":"<GIZLI>"}'::jsonb, timeout_milliseconds:=30000)
  where q.cik in (select q2.cik from sec_wa_req q2 left join net._http_response r on r.id=q2.req_id
                  where q2.req_id is null or r.status_code=429 or (r.id is null and q2.req_id < (select coalesce(max(id),0)-50 from net._http_response)) limit 5);
  get diagnostics n = row_count;
  insert into sec_wa_shares select q.cik, (u->>'end')::date, (u->>'val')::numeric, u->>'form', (u->>'filed')::date, u->>'fy', u->>'fp'
   from sec_wa_req q join net._http_response r on r.id=q.req_id and r.status_code=200, jsonb_array_elements(r.content::jsonb->'units'->'shares') u
   where not q.done on conflict do nothing;
  update sec_wa_req q set done=true from net._http_response r where r.id=q.req_id and r.status_code in (200,404) and not q.done;
  if n = 0 and not exists (select 1 from sec_wa_req where not done) then perform cron.unschedule('sec-wa'); end if;
  return n;
end $$;


--
-- Name: sh_csv(text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.sh_csv(line text) RETURNS text[]
    LANGUAGE sql IMMUTABLE
    AS $$
 select array_agg(case when m[1] like '"%' then replace(substr(m[1],2,length(m[1])-2),'""','"') else m[1] end order by o)
 from regexp_matches(line, '(?:^|,)("(?:[^"]|"")*"|[^,]*)', 'g') with ordinality t(m,o) $$;


--
-- Name: sh_daily_collect(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.sh_daily_collect() RETURNS jsonb
    LANGUAGE plpgsql
    SET statement_timeout TO '0'
    AS $$
declare a1 date; a2 date; dmin date; v_n int; v_u int; v_s int := 0; nreq int; nok int;
begin
  select count(*), count(*) filter (where h.status_code=200 and h.content like 'ticker,date,%') into nreq, nok
  from sh_daily_req q left join net._http_response h on h.id=q.req and h.created >= q.at - interval '2 minutes' where q.status='gonderildi';
  if nreq = 0 then return jsonb_build_object('durum','bekleyen yok'); end if;
  if nok < nreq then return jsonb_build_object('durum','yanıt eksik', 'beklenen', nreq, 'gelen', nok); end if;

  create temp table _shd on commit drop as
  select a[1] ticker, a[2]::date date, nullif(a[3],'')::float8 open, nullif(a[4],'')::float8 high, nullif(a[5],'')::float8 low, nullif(a[6],'')::float8 close,
         nullif(a[7],'')::float8 volume, nullif(a[8],'')::float8 closeadj, nullif(a[9],'')::float8 closeunadj, nullif(a[10],'')::date lastupdated, null::bigint permaticker
  from (select string_to_array(x, ',') a from sh_daily_req q join net._http_response h on h.id=q.req and h.created >= q.at - interval '2 minutes', unnest(string_to_array(h.content, E'\n')) with ordinality u(x,o)
        where q.status='gonderildi' and o>1 and x<>'') z;
  select min(date) into dmin from _shd;

  -- ticker → permaticker: sh_sep'te son günlerde o ticker'la görünen seri; yoksa sh_tickers2 (yalnız sh_q evrenindeki seriler)
  update _shd t set permaticker = m.permaticker from (select distinct on (ticker) ticker, permaticker from sh_sep where date >= dmin - 15 order by ticker, date desc) m where m.ticker=t.ticker;
  update _shd t set permaticker = m.permaticker from (select distinct on (t2.ticker) t2.ticker, t2.permaticker from sh_tickers2 t2 join sh_q q on q.permaticker=t2.permaticker order by t2.ticker, t2.lastpricedate desc nulls last) m
    where t.permaticker is null and m.ticker=t.ticker;
  insert into sh_daily_unmatched(d, ticker, close, volume) select date, ticker, close, volume from _shd t where permaticker is null and not exists (select 1 from sh_tickers2 t2 where t2.ticker=t.ticker) on conflict do nothing;
  get diagnostics v_u = row_count;

  -- iki çapa gün (en eski iki yüklü gün): ikisinde de aynı oranda değişen seri = split/temettü düzeltmesi → geçmişi ölçekle.
  -- Tek günde değişen = o günün fiyat düzeltmesi → yalnız o gün güncellenir.
  select min(d), max(d) into a1, a2 from (select distinct t.date d from _shd t where exists (select 1 from sh_sep s where s.date=t.date limit 1) order by 1 limit 2) x;
  if a1 is not null and a2 > a1 then
    with r1 as (select t.permaticker, t.closeadj/o.closeadj fa, t.close/o.close fc from _shd t join sh_sep o on o.permaticker=t.permaticker and o.date=a1
                where t.date=a1 and t.permaticker is not null and o.closeadj>0 and o.close>0 and t.closeadj>0 and t.close>0),
         r2 as (select t.permaticker, t.closeadj/o.closeadj fa, t.close/o.close fc from _shd t join sh_sep o on o.permaticker=t.permaticker and o.date=a2
                where t.date=a2 and t.permaticker is not null and o.closeadj>0 and o.close>0 and t.closeadj>0 and t.close>0),
         ch as (select r1.permaticker,
                  case when abs(r1.fa-1)>1e-6 and abs(r1.fa/r2.fa-1)<2e-3 then r1.fa else 1 end fa,
                  case when abs(r1.fc-1)>1e-3 and abs(r1.fc/r2.fc-1)<2e-3 then r1.fc else 1 end fc
                from r1 join r2 using (permaticker)),
         up as (update sh_sep s set closeadj = s.closeadj*ch.fa, open = s.open*ch.fc, high = s.high*ch.fc, low = s.low*ch.fc, close = s.close*ch.fc,
                       volume = s.volume/ch.fc
                from ch where (ch.fa<>1 or ch.fc<>1) and s.permaticker=ch.permaticker and s.date < a1 returning s.permaticker)
    select count(distinct permaticker) into v_s from up;
  end if;

  insert into sh_sep(permaticker,ticker,date,open,high,low,close,volume,closeadj,closeunadj,lastupdated)
  select distinct on (permaticker, date) permaticker,ticker,date,open,high,low,close,volume,closeadj,closeunadj,lastupdated from _shd where permaticker is not null order by permaticker, date
  on conflict (permaticker, date) do update set ticker=excluded.ticker, open=excluded.open, high=excluded.high, low=excluded.low, close=excluded.close, volume=excluded.volume, closeadj=excluded.closeadj, closeunadj=excluded.closeunadj, lastupdated=excluded.lastupdated;
  get diagnostics v_n = row_count;
  update sh_daily_req q set status='ok', n=(select count(*) from _shd t where t.date=q.d and t.permaticker is not null),
     n_unmatched=(select count(*) from _shd t where t.date=q.d and t.permaticker is null), n_rescaled=v_s, at=now() where q.status='gonderildi';
  return jsonb_build_object('durum','ok','satir',v_n,'eslesmeyen',v_u,'olceklenen_seri',v_s,'capa',jsonb_build_array(a1,a2));
end $$;


--
-- Name: sh_daily_fire(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.sh_daily_fire() RETURNS integer
    LANGUAGE plpgsql
    AS $$
declare k text; lo date; hi date; r record; n int := 0;
begin
  select value into k from runner_settings where key='sharadar_key';
  -- Üst sınır: New York saatiyle 17:00'den sonra o günün verisi de istenir (Sharadar önerilen çekim 17:20 ET).
  hi := ((now() at time zone 'America/New_York') - interval '17 hours')::date;
  -- son 3 yüklü gün (2 çapa + son gün) + eksik iş günleri
  select min(d) into lo from (select distinct date d from sh_sep where date > current_date - 30 order by 1 desc limit 3) x;
  if lo is null then raise exception 'sh_sep son 30 günde boş'; end if;
  for r in select g::date d from generate_series(lo, hi, interval '1 day') g where extract(isodow from g) < 6 loop
    insert into sh_daily_req(d, req, status, at)
    values (r.d, net.http_get('https://api.sharadar.com/v1.0/data/stocks?date='||r.d||'&limit=10000&api_key='||k, timeout_milliseconds:=120000), 'gonderildi', now())
    on conflict (d) do update set req=excluded.req, status='gonderildi', at=now(), n=null, n_unmatched=null, n_rescaled=null;
    n := n + 1;
  end loop;
  return n;
end $$;


--
-- Name: sh_ea_parse(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.sh_ea_parse() RETURNS integer
    LANGUAGE plpgsql
    SET statement_timeout TO '0'
    AS $$
declare v_n int;
begin
 insert into sh_ea
 select t.permaticker, a[1], a[2]::date, a[3]
 from sh_raw r, lateral unnest(string_to_array(r.content, E'\n')) with ordinality l(line, i), lateral (select string_to_array(l.line, ',') a) z
 left join sh_tickers2 t on t.ticker=z.a[1]
 where r.k like 'ev_%' and l.i>1 and l.line<>'' and ('|'||z.a[3]||'|') like '%|22|%'
 on conflict do nothing;
 get diagnostics v_n = row_count; return v_n;
end $$;


--
-- Name: sh_flags_build(integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.sh_flags_build(y integer) RETURNS integer
    LANGUAGE plpgsql
    AS $$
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
end $$;


--
-- Name: sh_flags_tick(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.sh_flags_tick() RETURNS integer
    LANGUAGE plpgsql
    AS $$
declare v_y int; v_n int;
begin
  if not exists (select 1 from pg_indexes where indexname='sh_sep_date_i') then
    create index sh_sep_date_i on sh_sep(date);
    return 0;
  end if;
  select y into v_y from sh_flags_q where not done order by y limit 1;
  if v_y is null then perform cron.unschedule('sh-flags'); return 0; end if;
  v_n := sh_flags_build(v_y);
  update sh_flags_q set done=true, n=v_n where y=v_y;
  return v_n;
end $$;


--
-- Name: sh_fund_parse(text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.sh_fund_parse(p_k text) RETURNS integer
    LANGUAGE plpgsql
    SET statement_timeout TO '0'
    AS $$
declare v_n int;
begin
 insert into sh_fund
 select t.permaticker, a[1], a[3]::date, a[4]::date, nullif(a[5],'')::date, nullif(a[6],'')::date,
  nullif(a[7],'')::numeric, nullif(a[8],'')::numeric, nullif(a[9],'')::numeric, nullif(a[10],'')::numeric, nullif(a[11],'')::numeric,
  nullif(a[12],'')::numeric, nullif(a[13],'')::numeric, nullif(a[14],'')::numeric, nullif(a[15],'')::numeric, nullif(a[16],'')::numeric, nullif(a[17],'')::numeric, nullif(a[18],'')::numeric
 from sh_raw r, lateral unnest(string_to_array(r.content, E'\n')) with ordinality l(line, i), lateral sh_csv(l.line) a
 left join sh_tickers2 t on t.ticker=a[1]
 where r.k=p_k and l.i>1 and l.line<>''
 on conflict do nothing;
 get diagnostics v_n = row_count; return v_n;
end $$;


--
-- Name: sh_fund_parse_all(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.sh_fund_parse_all() RETURNS integer
    LANGUAGE plpgsql
    SET statement_timeout TO '0'
    AS $$
declare r record; v_t int := 0;
begin
 for r in select j.k from sh_jobs j where j.k like 'fd_%' and j.status='ok' and not exists (select 1 from sh_fund_done d where d.k=j.k) order by j.k loop
   v_t := v_t + sh_fund_parse(r.k);
   insert into sh_fund_done values (r.k);
 end loop;
 return v_t;
end $$;


--
-- Name: sh_gece_collect(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.sh_gece_collect() RETURNS jsonb
    LANGUAGE plpgsql
    SET statement_timeout TO '0'
    AS $_$
declare v_key text; r record; res jsonb := '{}'; nrow int; v_skip int; n int; yeni_q int := 0; dolu_q int := 0; v_sep int;
begin
  select value into v_key from runner_settings where key='sharadar_key';

  -- 1) yanıtları al; dolu sayfada sonraki sayfayı iste
  for r in select j.k jk, j.url, j.at, h.status_code, h.content from sh_jobs j
           left join net._http_response h on h.id = j.req and h.created >= j.at - interval '2 minutes'
           where j.k like 'gece\_%' and j.status = 'gonderildi' loop
    if r.status_code = 200 and r.content like '%,%' then
      insert into sh_raw(k, content, at) values (r.jk, r.content, now()) on conflict (k) do update set content = excluded.content, at = now();
      update sh_jobs j set status = 'alindi' where j.k = r.jk;
      nrow := coalesce(array_length(string_to_array(rtrim(r.content, E'\n'), E'\n'), 1), 1) - 1;
      if nrow >= 10000 then
        v_skip := coalesce(substring(r.url from '&skip=([0-9]+)')::int, 0) + 10000;
        if v_skip <= 300000 then
          insert into sh_jobs(k, url, req, status, at)
          values (regexp_replace(r.jk, '_s[0-9]+$', '')||'_s'||v_skip, regexp_replace(r.url, '&skip=[0-9]+', '')||'&skip='||v_skip,
                  net.http_get(regexp_replace(r.url, '&skip=[0-9]+', '')||'&skip='||v_skip||'&api_key='||v_key, timeout_milliseconds:=300000), 'gonderildi', now())
          on conflict (k) do update set url = excluded.url, req = excluded.req, status = 'gonderildi', at = now();
        else
          res := res || jsonb_build_object('uyari', r.jk||' 300.000 satır sınırı');
        end if;
      end if;
    elsif r.status_code is null and r.at > now() - interval '10 minutes' then
      null; -- yanıt bekleniyor
    elsif r.status_code in (429, 500, 502, 503, 504) or r.status_code is null then
      update sh_jobs j set req = net.http_get(r.url||'&api_key='||v_key, timeout_milliseconds:=300000), at = now() where j.k = r.jk;
      res := res || jsonb_build_object(r.jk, 'tekrar istendi '||coalesce(r.status_code::text, 'yanıtsız'));
    else
      update sh_jobs j set status = 'hata '||r.status_code||' '||left(r.content, 100) where j.k = r.jk;
      res := res || jsonb_build_object(r.jk, 'hata '||r.status_code);
    end if;
  end loop;

  -- 2) alınanları işle (tickers önce, eşlemeler ona dayanıyor)
  for r in select j.k jk from sh_jobs j where j.k like 'gece\_%' and j.status = 'alindi'
           order by (split_part(j.k, '_', 2) <> 'tickers'), j.k loop
    n := sh_gece_parse(r.jk);
    update sh_jobs j set status = 'ok', at = now() where j.k = r.jk;
    res := res || jsonb_build_object(r.jk, n);
  end loop;

  -- 3) yeni ABD hissesi → sh_q (SPAC hariç; kural devir notunda)
  insert into sh_q(permaticker, ticker, req, status, n, at)
  select t.permaticker, t.ticker, null, 'bekliyor', null, now() from sh_tickers2 t
  where t.category like 'Domestic Common Stock%'
    and not (coalesce(t.siccode,'') = '6770' or coalesce(t.industry,'') = 'Shell Companies' or t.name ~* '\macquisition\M')
    and not exists (select 1 from sh_q q where q.permaticker = t.permaticker);
  get diagnostics yeni_q = row_count;
  if yeni_q > 0 then res := res || jsonb_build_object('sh_q_yeni', yeni_q); end if;

  -- 4) yeni hisselerin fiyat geçmişi: gelen yanıtları yaz, sıradakileri iste (tur başına 25)
  for r in select q.permaticker, h.status_code, h.content, q.at from sh_q q
           left join net._http_response h on h.id = q.req and h.created >= q.at - interval '2 minutes'
           where q.status = 'gonderildi' loop
    if r.status_code = 200 then
      insert into sh_sep(permaticker, ticker, date, open, high, low, close, volume, closeadj, closeunadj, lastupdated)
      select r.permaticker, a[1], a[2]::date, nullif(a[3],'')::float8, nullif(a[4],'')::float8, nullif(a[5],'')::float8, nullif(a[6],'')::float8,
             nullif(a[7],'')::float8, nullif(a[8],'')::float8, nullif(a[9],'')::float8, nullif(a[10],'')::date
      from (select string_to_array(x, ',') a from unnest(string_to_array(r.content, E'\n')) with ordinality u(x, o) where o > 1 and x <> '') z
      on conflict do nothing;
      get diagnostics v_sep = row_count;
      update sh_q set status = 'ok', n = v_sep, at = now() where permaticker = r.permaticker;
      dolu_q := dolu_q + 1;
    elsif r.status_code is null and r.at > now() - interval '10 minutes' then
      null;
    elsif r.status_code in (429, 500, 502, 503, 504) or r.status_code is null then
      update sh_q set req = null, status = 'bekliyor' where permaticker = r.permaticker;
    else
      update sh_q set status = 'hata '||r.status_code||' '||left(r.content, 100), at = now() where permaticker = r.permaticker;
    end if;
  end loop;
  if dolu_q > 0 then res := res || jsonb_build_object('fiyat_gecmisi_yazilan', dolu_q); end if;
  update sh_q q set ticker = t.ticker from sh_tickers2 t where t.permaticker = q.permaticker and q.status = 'bekliyor' and q.ticker is distinct from t.ticker;
  for r in select q.permaticker, q.ticker from sh_q q where q.status = 'bekliyor' and q.req is null order by q.permaticker limit 25 loop
    update sh_q set req = net.http_get('https://api.sharadar.com/v1.0/data/stocks?ticker='||r.ticker||'&date.gte=1997-01-01&limit=10000&api_key='||v_key, timeout_milliseconds:=120000),
      status = 'gonderildi', at = now() where permaticker = r.permaticker;
  end loop;

  -- 5) veri_log
  if res <> '{}'::jsonb then
    insert into veri_log(kapsam, sorun, kanit, islem, gerekce, durum)
    values ('US', 'Sharadar gece yenilemesi', res, 'sh_gece_collect: tickers/actions/events/fund/sp500 upsert; yeni hisse sh_q + fiyat geçmişi', 'gece işi', 'tamam');
  end if;
  return res;
end $_$;


--
-- Name: sh_gece_fire(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.sh_gece_fire() RETURNS integer
    LANGUAGE plpgsql
    AS $_$
declare v_key text; d0 date; n int := 0; r record;
begin
  select value into v_key from runner_settings where key='sharadar_key';
  select coalesce(max(j.at)::date - 2, current_date - 7) into d0 from sh_jobs j where j.k ~ '^gece_[a-z0-9]+$' and j.status='ok';
  d0 := least(d0, current_date - 2);
  for r in select * from (values
    ('gece_tickers', 'https://api.sharadar.com/v1.0/data/tickers?lastupdated.gte='||d0||'&limit=10000'),
    ('gece_actions', 'https://api.sharadar.com/v1.0/data/actions?date.gte='||d0||'&limit=10000'),
    ('gece_events',  'https://api.sharadar.com/v1.0/data/events?date.gte='||d0||'&limit=10000'),
    ('gece_fund',    'https://api.sharadar.com/v1.0/data/fundamentals?dimension=ARQ&lastupdated.gte='||d0||'&fields=ticker,dimension,calendardate,date,reportperiod,lastupdated,eps,epsdil,epsusd,netinccmn,revenue,sharesbas,shareswa,shareswadil,sharefactor,ncfcommon,marketcap,price&limit=10000'),
    ('gece_sp500',   'https://api.sharadar.com/v1.0/data/sp500?date.gte='||(d0 - 30)||'&limit=10000')
  ) v(jk, url) loop
    insert into sh_jobs(k, url, req, status, at)
    values (r.jk, r.url, net.http_get(r.url||'&api_key='||v_key, timeout_milliseconds:=300000), 'gonderildi', now())
    on conflict (k) do update set url=excluded.url, req=excluded.req, status='gonderildi', at=now();
    n := n + 1;
  end loop;
  update sh_jobs j set status='eski' where j.k ~ '^gece_[a-z0-9]+_s[0-9]+$' and j.status <> 'eski';
  return n;
end $_$;


--
-- Name: sh_gece_parse(text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.sh_gece_parse(p_k text) RETURNS integer
    LANGUAGE plpgsql
    SET statement_timeout TO '0'
    AS $_$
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
end $_$;


--
-- Name: sh_jobs_tick(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.sh_jobs_tick() RETURNS integer
    LANGUAGE plpgsql
    AS $$
declare r record; v_key text; v_busy int;
begin
  for r in select j.k, h.status_code, h.content from sh_jobs j join net._http_response h on h.id=j.req where j.status='gonderildi' loop
    if r.status_code=200 then
      insert into sh_raw(k,content) values (r.k, r.content) on conflict (k) do update set content=excluded.content, at=now();
      update sh_jobs set status='ok', at=now() where sh_jobs.k=r.k;
    elsif r.status_code=429 or r.status_code is null then update sh_jobs set req=null, status='bekliyor' where sh_jobs.k=r.k;
    else update sh_jobs set status='hata '||r.status_code||' '||left(r.content,100) where sh_jobs.k=r.k; end if;
  end loop;
  update sh_jobs set req=null, status='bekliyor' where status='gonderildi' and at < now()-interval '5 minutes';
  select count(*) into v_busy from sh_jobs where status='gonderildi';
  if v_busy < 3 then
    select value into v_key from runner_settings where key='sharadar_key';
    for r in select j.k, j.url from sh_jobs j where j.req is null order by j.k limit 3 - v_busy loop
      update sh_jobs set req=net.http_get(r.url||'&api_key='||v_key, timeout_milliseconds:=300000), status='gonderildi', at=now() where sh_jobs.k=r.k;
    end loop;
  end if;
  if not exists (select 1 from sh_jobs where req is null or status in ('gonderildi','bekliyor')) then perform cron.unschedule('sh-jobs'); end if;
  return 1;
end $$;


--
-- Name: sh_parse_all(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.sh_parse_all() RETURNS integer
    LANGUAGE plpgsql
    AS $_$
begin
  drop table if exists sh_actions;
  create table sh_actions as
  select a[1]::date date, a[2] action, a[3] ticker, a[4] name, nullif(nullif(a[5],''),'N/A') value_txt, nullif(a[6],'N/A') contraticker, nullif(a[7],'N/A') contraname
  from sh_raw r, unnest(string_to_array(r.content, E'\n')) with ordinality u(x,o), lateral (select sh_csv(x) a) z
  where r.k like 'actm\_%' and o>1 and x<>'';
  alter table sh_actions add column value float8;
  update sh_actions set value = case when value_txt ~ '^-?[0-9.]+([eE][-+]?[0-9]+)?$' then value_txt::float8 end where true;
  drop table if exists sh_sp500;
  create table sh_sp500 as
  select a[1]::date date, a[2] action, a[3] ticker, a[4] name, nullif(a[5],'N/A') contraticker, a[7] note
  from sh_raw r, unnest(string_to_array(r.content, E'\n')) with ordinality u(x,o), lateral (select sh_csv(x) a) z
  where (r.k like 'sp500\_%' or r.k like 'sp500h\_%') and o>1 and x<>'';
  insert into runner_settings(key,value,updated_at) values ('sh_parse_done', now()::text, now()) on conflict (key) do update set value=excluded.value, updated_at=now();
  return 1;
end $_$;


--
-- Name: sh_sp_members(date); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.sh_sp_members(d date) RETURNS TABLE(permaticker bigint)
    LANGUAGE sql STABLE
    AS $$
  with snap as (select max(date) sd from sh_sp500 where action='historical' and date<=d),
  base as (select s.ticker from sh_sp500 s, snap where s.action='historical' and s.date=snap.sd),
  chg as (select s.ticker, s.action, s.date from sh_sp500 s, snap where s.action in ('added','removed') and s.date > snap.sd and s.date <= d),
  fin as (select ticker from base where ticker not in (select ticker from chg where action='removed' and not exists (select 1 from chg c2 where c2.ticker=chg.ticker and c2.action='added' and c2.date>chg.date))
          union select ticker from chg c where action='added' and not exists (select 1 from chg c2 where c2.ticker=c.ticker and c2.action='removed' and c2.date>c.date))
  select distinct t.permaticker from fin join sh_tickers2 t on t.ticker=fin.ticker $$;


--
-- Name: sh_tick(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.sh_tick() RETURNS integer
    LANGUAGE plpgsql
    AS $$
declare r record; v_n int := 0; k text;
begin
  for r in select q.permaticker, q.ticker, h.status_code, h.content from sh_q q join net._http_response h on h.id=q.req where q.status='gonderildi' loop
    if r.status_code=200 then
      insert into sh_sep(permaticker,ticker,date,open,high,low,close,volume,closeadj,closeunadj,lastupdated)
      select r.permaticker, a[1], a[2]::date, nullif(a[3],'')::float8, nullif(a[4],'')::float8, nullif(a[5],'')::float8, nullif(a[6],'')::float8, nullif(a[7],'')::float8, nullif(a[8],'')::float8, nullif(a[9],'')::float8, nullif(a[10],'')::date
      from (select string_to_array(x, ',') a from unnest(string_to_array(r.content, E'\n')) with ordinality u(x,o) where o>1 and x<>'') z
      on conflict do nothing;
      get diagnostics v_n = row_count;
      update sh_q set status='ok', n=v_n, at=now() where permaticker=r.permaticker;
    elsif r.status_code=429 or r.status_code is null then
      update sh_q set req=null, status='bekliyor' where permaticker=r.permaticker;
    else
      update sh_q set status='hata '||r.status_code||' '||left(r.content,100), at=now() where permaticker=r.permaticker;
    end if;
  end loop;
  if not exists (select 1 from sh_q where status='gonderildi') then
    select value into k from runner_settings where key='sharadar_key';
    for r in select permaticker, ticker from sh_q where req is null order by permaticker limit 1 loop
      update sh_q set req=net.http_get('https://api.sharadar.com/v1.0/data/stocks?ticker='||r.ticker||'&date.gte=1997-01-01&limit=10000&api_key='||k, timeout_milliseconds:=120000), status='gonderildi', at=now() where permaticker=r.permaticker;
    end loop;
  end if;
  if not exists (select 1 from sh_q where req is null or status in ('gonderildi','bekliyor')) then perform cron.unschedule('sh-sep'); end if;
  return 1;
end $$;


--
-- Name: sh_watch(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.sh_watch() RETURNS integer
    LANGUAGE plpgsql
    AS $$
declare v_n int;
begin
  update sh_q set req=null, status='bekliyor' where status='gonderildi' and at < now() - interval '3 minutes';
  get diagnostics v_n = row_count;
  if exists (select 1 from sh_q where req is null or status in ('gonderildi','bekliyor')) and not exists (select 1 from cron.job where jobname='sh-sep') then
    perform cron.schedule('sh-sep', '1 seconds', 'set statement_timeout=0; select sh_tick()');
  end if;
  insert into runner_settings(key,value,updated_at) values ('sh_sep_durum',
    (select json_build_object('ok',count(*) filter (where status='ok'),'kalan',count(*) filter (where status is null or status in ('bekliyor','gonderildi')),'hata',count(*) filter (where status like 'hata%'),'takilan_sifirlanan',v_n,'saat',now())::text from sh_q), now())
    on conflict (key) do update set value=excluded.value, updated_at=now();
  return v_n;
end $$;


--
-- Name: shares_at(bigint, bigint, date); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.shares_at(p_sym bigint, p_cik bigint, rd date) RETURNS numeric
    LANGUAGE plpgsql STABLE
    AS $$
declare s_sec numeric; s_eod numeric; adj numeric; r numeric;
begin
  -- Hisse adedi kuralı (Efe, 2026-11-12): SEC = rd'ye kadar dosyalanmış, rapor tarihi ≤400 gün önce son 6 değerin medyanı.
  -- EODHD = rd'den önceki en son değer, rd sonrası splitlere göre ham adede çevrilir. İkisi 2 kattan fazla ayrışırsa:
  -- oran ~1000 ya da ~1/1000 ise SEC 1000'e göre düzeltilir, değilse EODHD kullanılır (ADR/sınıf farkı). Biri yoksa diğeri.
  select percentile_cont(0.5) within group (order by shares) into s_sec from (
    select shares from (select shares, filed, d from sec_cc_shares where cik=lpad(p_cik::text,10,'0') union all select shares, filed, d from sec_wa_shares where cik=lpad(p_cik::text,10,'0')) s
    where s.filed<=rd and s.d>=rd-400 and s.shares>0 order by s.filed desc, s.d desc limit 6) z;
  select h.shares into s_eod from shares_history h where h.symbol_id=p_sym and h.date<=rd and h.date>=rd-400 and h.shares>0 order by h.date desc limit 1;
  if s_eod is not null then
    select coalesce(exp(sum(ln(factor))),1) into adj from corp_splits where symbol_id=p_sym and kind='split' and date>rd and factor>0;
    s_eod := s_eod / adj;
  end if;
  if s_sec is null then return s_eod; end if;
  if s_eod is null then return s_sec; end if;
  r := s_sec / s_eod;
  if r between 0.5 and 2 then return s_sec; end if;
  if r between 500 and 2000 then return s_sec/1000; end if;
  if r between 0.0005 and 0.002 then return s_sec*1000; end if;
  return s_eod;
end $$;


--
-- Name: sharp_list(text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.sharp_list(p_only text) RETURNS jsonb
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
 -- Katalog: sert günler. spy = SPY'nin tümü; sp = S&P hisselerinden sabit rastgele 500 (md5 sırası) (2026-11-11)
 with s as (
   select e.* from cat_sharp_ev e join symbols y on y.id=e.symbol_id
   where (p_only='spy') = (y.code='SPY')
   order by case when p_only='sp' then md5(e.symbol_id::text||e.d::text) end, e.d desc
   limit case when p_only='sp' then 500 end)
 select coalesce(jsonb_agg(jsonb_build_object('symbol_id',s.symbol_id,'code',y.code,'start',s.d,'dir',s.dir,'z',s.z) order by s.d desc),'[]'::jsonb)
 from s join symbols y on y.id=s.symbol_id $$;


--
-- Name: sharp_series(bigint, double precision); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.sharp_series(p_symbol bigint, p_z double precision DEFAULT 2) RETURNS jsonb
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
-- Sert günler motoru (Katalog, test 70): z = günlük getiri / ortalama aralık (önceki 60 gün, (yüksek−düşük)/önceki kapanış). |z| ≥ p_z sert gün.
-- Çıktı: [tarih, açılış, yüksek, düşük, kapanış (düzeltilmiş), getiri, ortalama aralık, z, olay up/down, 5 gün sonraki getiri, 5 gün getiri / ortalama aralık]
with b as (
  select date d, open*adj_close/close o, high*adj_close/close h, low*adj_close/close l, adj_close c,
         lag(adj_close) over w pc, (high-low)/nullif(lag(close) over w,0) rg, lead(adj_close,5) over w c5
  from daily_bars where symbol_id=p_symbol and close>0 window w as (order by date)),
x as (select *, c/pc-1 r, avg(rg) over (order by d rows between 60 preceding and 1 preceding) a, count(rg) over (order by d rows between 60 preceding and 1 preceding) na from b)
select coalesce(jsonb_agg(jsonb_build_array(d, round(o::numeric,4), round(h::numeric,4), round(l::numeric,4), round(c::numeric,4),
  round(r::numeric,5), round(a::numeric,5), round((r/a)::numeric,2),
  case when na>=60 and r/a >= p_z then 'up' when na>=60 and r/a <= -p_z then 'down' end,
  round((c5/c-1)::numeric,5), round(((c5/c-1)/a)::numeric,2)) order by d), '[]'::jsonb)
from x where pc is not null
$$;


--
-- Name: sic_to_gics(integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.sic_to_gics(s integer) RETURNS text
    LANGUAGE sql IMMUTABLE
    AS $$
select case
 when s is null then null
 when s between 100 and 999 then 'Consumer Staples'
 when s between 1000 and 1099 or s between 1400 and 1499 then 'Materials'
 when s between 1200 and 1399 then 'Energy'
 when s = 1531 then 'Consumer Discretionary'
 when s between 1500 and 1799 then 'Industrials'
 when s between 2833 and 2836 then 'Health Care'
 when s between 2840 and 2844 then 'Consumer Staples'
 when s between 2000 and 2199 then 'Consumer Staples'
 when s between 2200 and 2399 then 'Consumer Discretionary'
 when s between 2700 and 2799 then 'Communication Services'
 when s between 2400 and 2899 then 'Materials'
 when s between 2900 and 2999 then 'Energy'
 when s = 3011 then 'Consumer Discretionary'
 when s between 3000 and 3099 then 'Materials'
 when s between 3100 and 3199 then 'Consumer Discretionary'
 when s between 3200 and 3399 then 'Materials'
 when s between 3570 and 3579 then 'Information Technology'
 when s between 3400 and 3599 then 'Industrials'
 when s between 3630 and 3639 or s = 3651 then 'Consumer Discretionary'
 when s between 3600 and 3699 then 'Information Technology'
 when s between 3710 and 3716 or s = 3751 then 'Consumer Discretionary'
 when s between 3700 and 3799 then 'Industrials'
 when s between 3840 and 3851 then 'Health Care'
 when s between 3800 and 3899 then 'Information Technology'
 when s between 3900 and 3999 then 'Consumer Discretionary'
 when s between 4950 and 4959 then 'Industrials'
 when s between 4000 and 4799 then 'Industrials'
 when s between 4800 and 4899 then 'Communication Services'
 when s between 4900 and 4999 then 'Utilities'
 when s = 5122 then 'Health Care'
 when s between 5140 and 5149 or s = 5180 then 'Consumer Staples'
 when s between 5000 and 5199 then 'Industrials'
 when s between 5400 and 5499 or s = 5912 then 'Consumer Staples'
 when s between 5200 and 5999 then 'Consumer Discretionary'
 when s = 6798 or s between 6500 and 6599 then 'Real Estate'
 when s between 6000 and 6799 then 'Financials'
 when s between 7000 and 7099 or s between 7200 and 7299 then 'Consumer Discretionary'
 when s between 7370 and 7379 then 'Information Technology'
 when s between 7300 and 7399 then 'Industrials'
 when s between 7500 and 7599 then 'Consumer Discretionary'
 when s between 7800 and 7899 then 'Communication Services'
 when s between 7900 and 7999 then 'Consumer Discretionary'
 when s between 8000 and 8099 or s = 8731 then 'Health Care'
 when s between 8200 and 8299 then 'Consumer Discretionary'
 when s between 8700 and 8799 then 'Industrials'
 when s between 8000 and 8999 then 'Industrials'
 when s >= 9000 then 'Financials'
 else null end $$;


--
-- Name: sirket_bilgi_al(text, jsonb); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.sirket_bilgi_al(tok text, satirlar jsonb) RETURNS integer
    LANGUAGE sql
    AS $$ select -1 $$;


--
-- Name: FUNCTION sirket_bilgi_al(tok text, satirlar jsonb); Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON FUNCTION public.sirket_bilgi_al(tok text, satirlar jsonb) IS 'Etkisiz. 21 Kasım 2026 ilk dolum için geçici kullanıldı; silinebilir.';


--
-- Name: sn_adaylar(text, bigint, date); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.sn_adaylar(p_ticker text, p_pt bigint, p_d0d date) RETURNS text[]
    LANGUAGE plpgsql STABLE
    AS $_$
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
end $_$;


--
-- Name: sn_collect(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.sn_collect() RETURNS jsonb
    LANGUAGE plpgsql
    AS $$
declare r record; j jsonb; v_n int; v_tp int; n_ok int := 0; n_err int := 0;
begin
  for r in select q.*, h.status_code, h.content, h.error_msg from stocknews_istek q
           join net._http_response h on h.id = q.req and h.created >= q.at - interval '2 minutes'
           where q.durum = 'gonderildi' loop
    begin
      if r.status_code = 200 and left(ltrim(r.content),1) = '{' then
        j := r.content::jsonb;
        v_tp := coalesce((j->>'total_pages')::int, 0);
        insert into stocknews_haber(eid, permaticker, sorgu_ticker, haber_tarihi, baslik, metin, kaynak, url, tip, sentiment, topics, tickers, cekildi)
        select r.eid, r.permaticker, r.adaylar[r.aday_i], (e->>'date')::timestamptz, e->>'title', e->>'text', e->>'source_name',
               e->>'news_url', e->>'type', e->>'sentiment', e->'topics', e->'tickers', now()
        from jsonb_array_elements(case when jsonb_typeof(j->'data')='array' then j->'data' else '[]'::jsonb end) e
        where e->>'news_url' is not null
        on conflict (eid, url) do nothing;
        get diagnostics v_n = row_count;
        if jsonb_array_length(coalesce(case when jsonb_typeof(j->'data')='array' then j->'data' end,'[]'::jsonb)) > 0 then
          if r.sayfa < v_tp then
            update stocknews_istek set sayfa = sayfa + 1, durum = 'bekliyor', haber = haber + v_n where eid = r.eid;
          else
            update stocknews_istek set durum = 'bitti', bulunan_ticker = adaylar[aday_i], haber = haber + v_n where eid = r.eid;
          end if;
        elsif r.aday_i < coalesce(array_length(r.adaylar,1),1) then
          update stocknews_istek set aday_i = aday_i + 1, sayfa = 1, durum = 'bekliyor' where eid = r.eid;
        else
          insert into stocknews_bos values (r.eid, to_jsonb(r.adaylar), left(r.content, 500))
            on conflict (eid) do update set denenen_tickerlar = excluded.denenen_tickerlar, cevap = excluded.cevap;
          update stocknews_istek set durum = 'bos' where eid = r.eid;
        end if;
        n_ok := n_ok + 1;
      else
        update stocknews_istek set durum = case when deneme >= 4 then 'hata' else 'bekliyor' end,
          hata = coalesce(r.status_code::text,'')||' '||coalesce(left(r.error_msg,80),'')||' '||coalesce(left(r.content,120),'') where eid = r.eid;
        n_err := n_err + 1;
      end if;
    exception when others then
      update stocknews_istek set durum = 'hata', hata = left(sqlerrm,200) where eid = r.eid;
      n_err := n_err + 1;
    end;
  end loop;
  return jsonb_build_object('islenen', n_ok, 'hata', n_err,
    'kalan', (select count(*) from stocknews_istek where durum in ('bekliyor','gonderildi')));
end $$;


--
-- Name: sn_fire(integer); Type: PROCEDURE; Schema: public; Owner: -
--

CREATE PROCEDURE public.sn_fire(IN p_max integer DEFAULT 100)
    LANGUAGE plpgsql
    AS $$
-- StockNews: olay başına sırayla aday ticker + sayfa; saniyede ~2 istek
declare v_key text; r record; i int := 0;
begin
  select value into v_key from runner_settings where key = 'stocknews_api_key';
  if v_key is null then raise exception 'stocknews_api_key yok'; end if;
  for r in select eid, adaylar[aday_i] t, d0d, sayfa from stocknews_istek where durum = 'bekliyor' order by d0d desc, eid limit p_max loop
    update stocknews_istek set
      req = net.http_get('https://stocknewsapi.com/api/v1?tickers='||r.t||'&date='||to_char(r.d0d-30,'MMDDYYYY')||'-'||to_char(r.d0d+20,'MMDDYYYY')
                         ||'&items=100&page='||r.sayfa||'&token='||v_key, timeout_milliseconds := 60000),
      at = now(), durum = 'gonderildi', hata = null, deneme = deneme + 1
    where eid = r.eid;
    i := i + 1;
    if i % 2 = 0 then commit; perform pg_sleep(1.05); end if;
  end loop;
  commit;
end $$;


--
-- Name: sn_yukle(text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.sn_yukle(p_liste text) RETURNS integer
    LANGUAGE plpgsql
    AS $$
declare v_n int;
begin
  insert into stocknews_istek(eid, permaticker, ticker, d0d, adaylar)
  select split_part(r,',',1)::bigint, split_part(r,',',2)::bigint, split_part(r,',',3), to_date(split_part(r,',',4),'YYMMDD'),
         sn_adaylar(split_part(r,',',3), split_part(r,',',2)::bigint, to_date(split_part(r,',',4),'YYMMDD'))
  from unnest(string_to_array(p_liste, ';')) r where r <> ''
  on conflict (eid) do nothing;
  get diagnostics v_n = row_count;
  return v_n;
end $$;


--
-- Name: snapi_step(integer, integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.snapi_step(n integer DEFAULT 2, cap integer DEFAULT 15000) RETURNS integer
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare k int; used int;
begin
  create temp table _s on commit drop as select q.*, r.status_code sc, r.content c from snapi_req q join net._http_response r on r.id=q.rid;
  insert into snapi_ratings(ticker,typ,firm,prev_rating,cur_rating,prev_pt,cur_pt,dt,raw)
    select s.ticker, x->>'Type', x->>'Analyst Firm', x->>'Previous Rating', x->>'Current Rating', x->>'Previous Price Target', x->>'Current Price Target', (x->>'Datetime')::timestamptz, x
    from (select ticker, c::jsonb j from _s where sc=200 and left(btrim(c),1)='{') s cross join lateral jsonb_array_elements(coalesce(s.j->'data','[]'::jsonb)) x on conflict do nothing;
  insert into snapi_q(ticker,page) select s.ticker, g from (select ticker, page, c::jsonb j from _s where sc=200 and left(btrim(c),1)='{') s cross join lateral generate_series(2, least(coalesce((s.j->>'total_pages')::int,1),50)) g where s.page=1;
  insert into snapi_q(ticker,page,tries) select ticker,page,tries+1 from _s where (sc is null or sc in (429,500,502,503)) and tries<3;
  delete from net._http_response r using _s where r.id=_s.rid;
  delete from snapi_req q using _s where q.rid=_s.rid;
  select value::int into used from runner_settings where key='snapi_calls_tradelab';
  if used >= cap then return 0; end if;
  with nx as (delete from snapi_q where id in (select id from snapi_q order by page, id limit n) returning *)
  insert into snapi_req select id, ticker, page, tries, net.http_get('https://stocknewsapi.com/api/v1/ratings?tickers='||ticker||'&items=100&page='||page||'&token='||(select value from runner_settings where key='stocknews_api_key'), timeout_milliseconds:=20000) from nx;
  get diagnostics k = row_count;
  update runner_settings set value=(used+k)::text where key='snapi_calls_tradelab';
  return (select count(*) from snapi_q) + (select count(*) from snapi_req);
end $$;


--
-- Name: sp500_match_list(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.sp500_match_list() RETURNS jsonb
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
  select coalesce(jsonb_agg(jsonb_build_object('rid',m.rid,'ticker',m.ticker,'start',m.start_date,'end',m.end_date,
    'code', coalesce(p.secim, '— (2000 öncesi ya da eşleşme yok)'),'name',coalesce(p.isim, m.name),
    'first',m.first_date,'last',m.last_date,'cov',round(m.cov*100),'grup',m.grup,'adaylar',m.adaylar) order by m.grup, m.ticker, m.start_date),'[]'::jsonb)
  from sp500_match m left join lateral (
    select case when count(*)>1 then string_agg(x.code || ' (' || to_char(x.date_from,'YYYY') || '–' || to_char(x.date_to,'YYYY') || ')', ', ' order by x.date_from)
                else max(x.code) end secim,
           string_agg(s.name, ' → ' order by x.date_from) isim
    from sp500_periods x join symbols s on s.id=x.symbol_id where x.rid=m.rid) p on true $$;


--
-- Name: sp500_membership(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.sp500_membership() RETURNS jsonb
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
  select coalesce(jsonb_agg(x order by x->>'ticker', x->>'from'),'[]'::jsonb) from (
    select jsonb_build_object('ticker',p.ticker,'symbol_id',s.id,'code',s.code,'name',s.name,'from',p.date_from,'to',p.date_to,'bars',coalesce(t.n_bars,0)) x
    from sp500_periods p join symbols s on s.id=p.symbol_id left join symbol_stats t on t.symbol_id=s.id
    union all
    select jsonb_build_object('ticker',m.ticker,'symbol_id',null,'code',null,'name',null,'from',m.start_date,'to',m.end_date,'bars',0)
    from sp500_match m where not exists (select 1 from sp500_periods p where p.rid=m.rid)) q $$;


--
-- Name: sp_full_tick(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.sp_full_tick() RETURNS integer
    LANGUAGE plpgsql
    AS $$
declare k text; r record; n int := 0;
begin
  select value into k from runner_settings where key='av_key';
  for r in select q.av_code, h.content from sp_full_q q join net._http_response h on h.id=q.req where not q.done loop
    begin
      if r.content ilike '%burst%' or r.content ilike '%rate limit%' then update sp_full_q set req=null, status='rate' where av_code=r.av_code;
      elsif r.content like '%"data"%' then update sp_full_q set done=true, status='ok', data=(r.content::jsonb)->'data' where av_code=r.av_code;
      else update sp_full_q set done=true, status=left(r.content,120) where av_code=r.av_code; end if;
    exception when others then update sp_full_q set done=true, status='parse' where av_code=r.av_code; end;
  end loop;
  for r in select av_code from sp_full_q where not done and req is null limit 1 loop
    update sp_full_q set req=net.http_get('https://www.alphavantage.co/query?function=SPLITS&symbol='||r.av_code||'&apikey='||k) where av_code=r.av_code; n:=n+1;
  end loop;
  if not exists (select 1 from sp_full_q where not done) then perform cron.unschedule('sp-full'); end if;
  return n;
end $$;


--
-- Name: sp_mp_build(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.sp_mp_build() RETURNS integer
    LANGUAGE plpgsql
    SET statement_timeout TO '0'
    AS $$
begin
drop table if exists sp_me; drop table if exists sp_mpx; drop table if exists sp_mp;
create table sp_me as select d, row_number() over (order by d) i from (select max(date) d from daily_bars where symbol_id=50666 and date between '2002-01-01' and '2026-10-31' group by date_trunc('month',date)) z;
create table sp_mpx as select b.symbol_id, m.i, m.d, b.adj_close a from sp_me m join daily_bars b on b.date=m.d where b.symbol_id in (select symbol_id from sp500_periods);
create index on sp_mpx(symbol_id, i);
create table sp_mp as
with mem as (select m.d, m.i, p.symbol_id from sp_me m join sp500_periods p on m.d>=p.date_from and m.d<=coalesce(p.date_to,'9999-12-31'))
select mem.d, mem.i, mem.symbol_id, x0.a a0,
 x1.a/x12.a-1 r121, x0.a/x1.a-1 r1,
 coalesce(xn.a, (select q.adj_close from daily_bars q where q.symbol_id=mem.symbol_id and q.date<=(select d from sp_me where i=mem.i+1) order by q.date desc limit 1))/x0.a-1 fwd
from mem join sp_mpx x0 on x0.symbol_id=mem.symbol_id and x0.i=mem.i
left join sp_mpx x1 on x1.symbol_id=mem.symbol_id and x1.i=mem.i-1
left join sp_mpx x12 on x12.symbol_id=mem.symbol_id and x12.i=mem.i-12
left join sp_mpx xn on xn.symbol_id=mem.symbol_id and xn.i=mem.i+1
where mem.i < (select max(i) from sp_me);
return (select count(*) from sp_mp);
end $$;


--
-- Name: sp_quality(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.sp_quality() RETURNS integer
    LANGUAGE plpgsql
    SET statement_timeout TO '0'
    AS $$
begin
drop table if exists sp_q;
create table sp_q as
with m as (select distinct p.symbol_id, b.date, b.close, b.volume, lag(b.close) over (partition by p.symbol_id, p.rid order by b.date) pc, lead(b.close) over (partition by p.symbol_id, p.rid order by b.date) nc
  from sp500_periods p join daily_bars b on b.symbol_id=p.symbol_id and b.date>=greatest(p.date_from,'2000-01-01') and b.date<=coalesce(p.date_to,'2026-12-31')),
r as (select symbol_id, date, close/pc-1 r1, nc/close-1 r2, volume from m)
select symbol_id, count(*) days,
 count(*) filter (where abs(r1)>0.5 and abs(r2)>0.33 and sign(r1)<>sign(r2)) spikes,
 count(*) filter (where coalesce(volume,0)=0) zero_vol
from r group by symbol_id;
return (select count(*) from sp_q);
end $$;


--
-- Name: sp_remove(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.sp_remove() RETURNS integer
    LANGUAGE plpgsql
    SET statement_timeout TO '0'
    AS $$
declare ids bigint[]; begin
select array_agg(symbol_id) into ids from sp_removed_20261112;
delete from sp500_periods where symbol_id = any(ids);
delete from samples where symbol_id = any(ids);
delete from fin_q where symbol_id = any(ids);
delete from eps_hist where symbol_id = any(ids);
delete from corp_split_fix where symbol_id = any(ids);
delete from cik_lu where symbol_id = any(ids);
delete from symbols where id = any(ids);
return array_length(ids,1); end $$;


--
-- Name: spf_collect(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.spf_collect() RETURNS jsonb
    LANGUAGE plpgsql
    AS $$
declare r record; v_n int; n_var int := 0; n_yok int := 0; n_err int := 0;
begin
  for r in select q.cik, q.permaticker, h.status_code, h.content, h.error_msg
           from sec_public_float_istek q join net._http_response h on h.id = q.req and h.created >= q.at - interval '2 minutes'
           where q.durum = 'gonderildi' loop
    begin
      if r.status_code = 200 and left(r.content,1) = '{' then
        insert into sec_public_float(cik, permaticker, end_date, val_usd, accn, form, fy, fp, filed, frame, alindi)
        select r.cik, r.permaticker, (e->>'end')::date, (e->>'val')::numeric, e->>'accn', e->>'form',
               (e->>'fy')::int, e->>'fp', (e->>'filed')::date, e->>'frame', now()
        from jsonb_array_elements(case when jsonb_typeof(r.content::jsonb->'units'->'USD')='array'
                                       then r.content::jsonb->'units'->'USD' else '[]'::jsonb end) e
        on conflict (cik, accn, end_date) do update set val_usd = excluded.val_usd, form = excluded.form, fy = excluded.fy,
          fp = excluded.fp, filed = excluded.filed, frame = excluded.frame, permaticker = excluded.permaticker, alindi = now();
        get diagnostics v_n = row_count;
        insert into sec_public_float_durum values (r.cik, case when v_n > 0 then 'veri_var' else 'veri_yok' end, v_n, now())
          on conflict (cik) do update set durum = excluded.durum, satir = excluded.satir, alindi = now();
        update sec_public_float_istek set durum = 'bitti' where cik = r.cik;
        if v_n > 0 then n_var := n_var + 1; else n_yok := n_yok + 1; end if;
      elsif r.status_code = 404 then
        insert into sec_public_float_durum values (r.cik, 'veri_yok', 0, now())
          on conflict (cik) do update set durum = 'veri_yok', satir = 0, alindi = now();
        update sec_public_float_istek set durum = 'bitti' where cik = r.cik;
        n_yok := n_yok + 1;
      else
        update sec_public_float_istek set durum = 'hata', hata = coalesce(r.status_code::text,'')||' '||coalesce(left(r.error_msg,80),'') where cik = r.cik;
        n_err := n_err + 1;
      end if;
    exception when others then
      update sec_public_float_istek set durum = 'hata', hata = left(sqlerrm,200) where cik = r.cik;
      n_err := n_err + 1;
    end;
  end loop;
  return jsonb_build_object('veri_var', n_var, 'veri_yok', n_yok, 'hata', n_err,
    'kalan', (select count(*) from sec_public_float_istek where durum in ('bekliyor','gonderildi')));
end $$;


--
-- Name: spf_fire(integer, boolean); Type: PROCEDURE; Schema: public; Owner: -
--

CREATE PROCEDURE public.spf_fire(IN p_max integer DEFAULT 400, IN p_hata boolean DEFAULT false)
    LANGUAGE plpgsql
    AS $$
-- SEC dei/EntityPublicFloat indirme; saniyede en çok 4 istek
declare v_ua text; r record; i int := 0;
begin
  select value into v_ua from runner_settings where key = 'sec_ua';
  if v_ua is null then raise exception 'sec_ua yok'; end if;
  for r in select cik from sec_public_float_istek
           where durum = case when p_hata then 'hata' else 'bekliyor' end and deneme < 4
           order by cik limit p_max loop
    update sec_public_float_istek set
      req = net.http_get('https://data.sec.gov/api/xbrl/companyconcept/CIK'||lpad(r.cik::text,10,'0')||'/dei/EntityPublicFloat.json',
            headers := jsonb_build_object('User-Agent', v_ua), timeout_milliseconds := 30000),
      at = now(), durum = 'gonderildi', hata = null, deneme = deneme + 1
    where cik = r.cik;
    i := i + 1;
    if i % 4 = 0 then commit; perform pg_sleep(1.05); end if;
  end loop;
  commit;
end $$;


--
-- Name: spin_split_auto(bigint); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.spin_split_auto(p_symbol bigint) RETURNS integer
    LANGUAGE plpgsql
    AS $$
declare e record; r float8; nid bigint; s record; n int := 0; ncode text;
begin
  select * into s from symbols where id=p_symbol;
  for e in select * from corp_splits where symbol_id=p_symbol and kind='spin-off' and in_price order by date desc loop
    select ((select close*adj_factor from daily_bars where symbol_id=p_symbol and date>=e.date order by date limit 1) /
            nullif((select close*adj_factor from daily_bars where symbol_id=p_symbol and date<e.date order by date desc limit 1),0) - 1)
      into r;
    if r is null or abs(r) <= 0.10 then continue; end if;
    ncode := s.code || '_pre' || to_char(e.date,'YYYY');
    insert into symbols(code, exchange, name, market, type, currency, is_delisted, extra)
    values (ncode, s.exchange, coalesce(s.name,'') || ' (spin-off öncesi)', s.market, s.type, s.currency, true,
            jsonb_build_object('spin_off', jsonb_build_object('date', e.date, 'devam', s.code, 'oran', e.ratio, 'getiri', round(r::numeric,4))))
    on conflict (code, exchange) do update set extra = excluded.extra returning id into nid;
    -- 2026-11-12: seri yeniden indirildiyse _pre sembolünde aynı günler zaten var; çakışanlar yeni indirilenle değiştirilir
    delete from daily_bars d where d.symbol_id=nid and d.date in (select date from daily_bars where symbol_id=p_symbol and date < e.date);
    update daily_bars set symbol_id=nid where symbol_id=p_symbol and date < e.date;
    delete from corp_divs d where d.symbol_id=nid and exists (select 1 from corp_divs x where x.symbol_id=p_symbol and x.date=d.date and x.date < e.date);
    update corp_divs set symbol_id=nid where symbol_id=p_symbol and date < e.date;
    delete from corp_splits d where d.symbol_id=nid and exists (select 1 from corp_splits x where x.symbol_id=p_symbol and x.date=d.date and x.date < e.date);
    update corp_splits set symbol_id=nid where symbol_id=p_symbol and date < e.date;
    delete from corp_splits where symbol_id=p_symbol and date=e.date;
    update symbols set extra = coalesce(extra,'{}'::jsonb) || jsonb_build_object('spin_off', jsonb_build_object('date', e.date, 'onceki', ncode)) where id=p_symbol;
    if not exists (select 1 from sp500_periods where symbol_id=nid) then
      insert into sp500_periods select rid, ticker, ncode, nid, date_from, e.date - 1, 'spin-off: seri bölündü'
        from sp500_periods where symbol_id=p_symbol and date_from < e.date;
    end if;
    update sp500_periods set date_from = e.date, kural='spin-off: seri bölündü' where symbol_id=p_symbol and date_from < e.date and coalesce(date_to,'2999-01-01') >= e.date;
    delete from sp500_periods where symbol_id=p_symbol and date_to < e.date;
    insert into load_batches(symbol_id, batch, processed_at) select nid, batch, now() from load_batches where symbol_id=p_symbol on conflict do nothing;
    perform adj_compute(nid); perform dq_run_all(nid::int);
    perform adj_compute(p_symbol);
    n := n + 1;
  end loop;
  return n;
end $$;


--
-- Name: split_kind(text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.split_kind(p_ratio text) RETURNS text
    LANGUAGE sql IMMUTABLE
    AS $$
  select case when a = 1 or b = 1 or (a/g <= 20 and b/g <= 20) then 'split' else 'spin-off' end
  from (select round(split_part(p_ratio,'/',1)::numeric)::int a, round(split_part(p_ratio,'/',2)::numeric)::int b) x,
       lateral (select gcd(x.a, x.b) g) y $$;


--
-- Name: split_realign(bigint); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.split_realign(p_symbol bigint) RETURNS integer
    LANGUAGE plpgsql
    AS $$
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
end $$;


--
-- Name: split_scan(bigint); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.split_scan(p bigint) RETURNS void
    LANGUAGE plpgsql
    AS $$
begin
  insert into split_scan_res
  select p, date, c/pc, case when nc is not null and abs(ln(nc/pc)) < 0.1 then 'iğne' else 'kayıtsız sıçrama' end
  from (select date, close c, lag(close) over w pc, lead(close) over w nc from daily_bars where symbol_id=p and date>='2011-06-01' and close>0 window w as (order by date)) x
  where pc>0 and abs(ln(c/pc)) > 0.6
    and exists (select 1 from unnest(array[2,3,4,5,8,10,15,20,25,30,40,50,100]::float8[]) k where abs(abs(ln(c/pc)) - ln(k)) < 0.05)
    and not exists (select 1 from corp_splits s where s.symbol_id=p and s.kind='split' and s.in_price and abs(s.date - x.date) <= 5);
  insert into split_scan_res select p, date, factor, 'fiyatta görünmeyen split' from corp_splits where symbol_id=p and kind='split' and not in_price and date>='2011-06-01';
end $$;


--
-- Name: split_scan2(bigint); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.split_scan2(p bigint) RETURNS void
    LANGUAGE plpgsql
    AS $$
begin
  delete from split_scan2_res where symbol_id=p;
  insert into split_scan2_res
  with b as (
    select date, close c, lag(close) over w pc, lead(close) over w nc,
      avg(ln(close)) over (order by date rows between 5 preceding and 1 preceding) pre,
      avg(ln(close)) over (order by date rows between current row and 4 following) post
    from daily_bars where symbol_id=p and close>0 and date>='2000-01-01' window w as (order by date)),
  cand as (
    select date, ln(c/pc) j, post-pre sh from b
    where pc>0 and abs(ln(c/pc))>0.4 and abs(post-pre)>0.4 and sign(post-pre)=sign(ln(c/pc)) and abs((post-pre)-ln(c/pc))<0.3
      and not (nc is not null and abs(ln(nc/pc))<0.15)),
  src as (
    select date d, factor f, 'biz' s from corp_splits where symbol_id=p and kind='split'
    union all select av_d, av_f, 'av' from pilot_cmp where symbol_id=p and av_d is not null),
  m as (
    select c.*, (select s.f||'|'||s.s from src s where abs(s.d-c.date)<=5 and s.f>0 and s.f<>1
                  and abs(c.j + ln(s.f)) < greatest(0.35*abs(ln(s.f)),0.15) order by abs(c.j+ln(s.f)) limit 1) hit
    from cand c)
  select p, date, j, sh, split_part(hit,'|',1)::float8, split_part(hit,'|',2),
    case when hit is not null then 'kaynaklı'
         when exists (select 1 from unnest(array[1.5,2,2.5,3,4,5,6,7,8,10,12,15,20,25,30,35,40,50,60,75,80,100,150,200,250,500,1000]::float8[]) k where abs(abs(j)-ln(k))<0.15) then 'standart oran, kaynaksız'
         else 'açıklanamayan' end
  from m;
end $$;


--
-- Name: split_scan_tick(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.split_scan_tick() RETURNS integer
    LANGUAGE plpgsql
    AS $$
declare r record; n int:=0; t0 timestamptz := clock_timestamp();
begin
  for r in select symbol_id from split_scan_q where not done limit 500 for update skip locked loop
    exit when clock_timestamp()-t0 > interval '75 seconds';
    perform split_scan(r.symbol_id); update split_scan_q set done=true where symbol_id=r.symbol_id; n:=n+1;
  end loop;
  if n=0 then perform cron.unschedule(jobname) from cron.job where jobname like 'ss-q%'; end if;
  return n;
end $$;


--
-- Name: split_sweep(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.split_sweep() RETURNS void
    LANGUAGE plpgsql
    SET statement_timeout TO '0'
    AS $$
declare r record;
begin
  for r in select distinct s.symbol_id from corp_splits s where s.kind='split' and not s.in_price and s.symbol_id in (select symbol_id from universe_ms2) loop
    perform adj_compute(r.symbol_id);
  end loop;
  perform cron.unschedule('split-sweep');
end $$;


--
-- Name: splits_verify(bigint); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.splits_verify(p_symbol bigint) RETURNS void
    LANGUAGE sql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
  update corp_splits s set
    -- 2026-12-18: in_price_sabit doluysa o kullanılır
    in_price = coalesce(s.in_price_sabit, (
      select abs(ln(p.close / c.close) - ln(s.factor)) <= abs(ln(p.close / c.close))
      from (select close from daily_bars where symbol_id=s.symbol_id and date < s.date and close > 0 order by date desc limit 1) p,
           (select close from daily_bars where symbol_id=s.symbol_id and date >= s.date and close > 0 order by date limit 1) c), false),
    -- hacim: split sonrası/öncesi 60 günlük medyan oranı split oranına 1'den daha yakınsa EODHD hacmi bu split için ham
    -- 2026-12-18: vol_raw_sabit doluysa o kullanılır
    vol_raw = coalesce(s.vol_raw_sabit, (
      select abs(ln(a.m / b.m) - ln(s.factor)) < abs(ln(a.m / b.m))
      from (select percentile_cont(0.5) within group (order by volume) m from (select volume from daily_bars where symbol_id=s.symbol_id and date < s.date and volume > 0 order by date desc limit 60) x) b,
           (select percentile_cont(0.5) within group (order by volume) m from (select volume from daily_bars where symbol_id=s.symbol_id and date >= s.date and volume > 0 order by date limit 60) x) a
      where a.m > 0 and b.m > 0), false)
  where s.symbol_id=p_symbol and s.factor > 0 $$;


--
-- Name: strategies_set_no(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.strategies_set_no() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
begin
  -- Analiz ve strateji ayrı sırada numaralanır (Efe, 2026-11-12); sonucu yazılınca numara alır, bekleyenler numarasız.
  -- Kaldırılanlar (hidden) numara almaz (2026-11-19).
  if new.no is null and coalesce(new.kind,'test')<>'test' and new.result_short is not null and not coalesce(new.hidden,false) then
    select coalesce(max(no),0)+1 into new.no from strategies where kind=new.kind and id<>new.id and not coalesce(hidden,false);
  end if;
  return new;
end $$;


--
-- Name: swing_build_ath(integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.swing_build_ath(p_year integer) RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    SET statement_timeout TO '1800s'
    AS $$
-- ATHunter build_ath_events mantığı. Farklar: geçmiş 2010'dan başlar (2010 öncesi tepe görülmez; pre2016_high yok),
-- likidite sıralaması borsadan çıkanlar dahil, rs_score ve haber kaynağı (gap_reasons) yok → katalizör yalnız 'bilanco' / 'bilinmiyor'.
declare P jsonb; v_rv text; v_elim numeric := 0.25; v_ins integer; v_hist integer; v_post integer;
  p_min_months numeric; p_split_days int; p_min_history int; p_min_post_range numeric; p_ma_jump numeric;
  v_start date := make_date(p_year,1,1); v_end date := make_date(p_year,12,31);
begin
  select version, params into v_rv, P from swing_rule_sets where setup = 'ATH' and is_active;
  p_min_months := coalesce((P->>'min_months')::numeric, 6); p_split_days := coalesce((P->>'split_days')::int, 3);
  p_min_history := coalesce((P->>'min_history')::int, 250); p_min_post_range := coalesce((P->>'min_post_range')::numeric, 0.01);
  p_ma_jump := coalesce((P->>'ma_jump')::numeric, 0.10);
  delete from swing_ath_raw where rule_version = v_rv and event_date between v_start and v_end;

  create temp table _ath_b on commit drop as
  with uni as (
    select s.id, s.code, s.exchange as ex
    from symbols s join swing_liq liq on liq.symbol_id = s.id and liq.year = p_year
    where s.exchange in ('US','IS') and s.type = 'hisse'
      and liq.median_turnover is not null and liq.turnover_rank >= v_elim
      and swing_list_eligible(s.code, s.name, s.exchange, s.extra->>'venue')
  ),
  r as (
    select u.id, u.code, u.ex, p.date, p.adj_close::float8 as c,
           max(p.adj_close::float8) over (partition by u.id order by p.date rows between unbounded preceding and 1 preceding) as rm,
           row_number() over (partition by u.id order by p.date) - 1 as hist
    from uni u join daily_bars p on p.symbol_id = u.id
    where p.adj_close is not null and p.date <= v_end
  ),
  rec as (select r.* from r where r.c > coalesce(r.rm, -1e30)),
  chain as (
    select rec.*, lag(c) over w as prev_close, lag(date) over w as prev_date
    from rec window w as (partition by id order by date)
  )
  select * from chain
  where date between v_start and v_end
    and prev_close is not null and prev_date is not null
    and (date - prev_date) / 30.44 >= p_min_months
    and round((date - prev_date) / 30.44, 1) >= p_min_months
    and not exists (select 1 from swing_splits sp where sp.symbol_id = chain.id
                    and sp.split_date between chain.date - p_split_days and chain.date + p_split_days);

  create temp table _ath_c on commit drop as
  select b.*, pr.post_rng, pr.post_n, st.volume, st.high, st.low, st.rc, st.av50, st.sma50, st.n50, st.d5, st.pc1, st.d1
  from _ath_b b
  left join lateral (select avg((p.high - p.low) / nullif(p.close,0)) post_rng, count(*) post_n
     from (select p.high, p.low, p.close from daily_bars p where p.symbol_id = b.id and p.date > b.date order by p.date limit 10) p) pr on true
  left join lateral (select
      max(x.volume) filter (where x.rn = 1) as volume, max(x.high::float8) filter (where x.rn = 1) as high,
      max(x.low::float8) filter (where x.rn = 1) as low, max(x.close::float8) filter (where x.rn = 1) as rc,
      avg(x.volume) filter (where x.rn between 2 and 51) as av50, avg(x.adj_close::float8) filter (where x.rn <= 50) as sma50,
      count(*) filter (where x.rn <= 50) as n50, max(x.date) filter (where x.rn = 6) as d5,
      max(x.adj_close::float8) filter (where x.rn = 2) as pc1, max(x.date) filter (where x.rn = 2) as d1
    from (select p.date, p.volume, p.high, p.low, p.close, p.adj_close, row_number() over (order by p.date desc) rn
          from daily_bars p where p.symbol_id = b.id and p.date <= b.date and p.adj_close is not null
          order by p.date desc limit 51) x) st on true;

  select count(*) into v_hist from _ath_c where hist < p_min_history;
  select count(*) into v_post from _ath_c where not (hist < p_min_history) and post_n >= 10 and post_rng < p_min_post_range and c / nullif(pc1,0) - 1 >= p_ma_jump;

  insert into swing_ath_raw (symbol_id, exchange, code, event_date, prev_peak_close, prev_peak_date, months_since,
    rule_version, base_depth_pct, break_margin_pct, rvol, close_pos, sma50_dist_pct, earnings_near, catalyst)
  select c.id, c.ex, c.code, c.date, c.prev_close, c.prev_date, round((c.date - c.prev_date) / 30.44, 1), v_rv,
    round(((bm.mn / c.prev_close - 1) * 100)::numeric, 2),
    round(((c.c / c.prev_close - 1) * 100)::numeric, 2),
    round((c.volume / nullif(c.av50, 0))::numeric, 2),
    round(((c.rc - c.low) / nullif(c.high - c.low, 0))::numeric, 2),
    case when c.n50 >= 50 then round(((c.c / c.sma50 - 1) * 100)::numeric, 2) end,
    exists (select 1 from events ec where ec.symbol_id = c.id and ec.event_type = 'bilanço' and ec.event_date between coalesce(c.d5, c.date - 7) and c.date),
    case when exists (select 1 from events ec where ec.symbol_id = c.id and ec.event_type = 'bilanço' and ec.event_date between coalesce(c.d5, c.date - 7) and c.date) then 'bilanco' else 'bilinmiyor' end
  from _ath_c c
  left join lateral (select min(p.adj_close::float8) mn from daily_bars p where p.symbol_id = c.id and p.date >= c.prev_date and p.date <= c.date) bm on true
  where not (c.hist < p_min_history)
    and not (c.post_n >= 10 and c.post_rng < p_min_post_range and coalesce(c.c / nullif(c.pc1,0) - 1 >= p_ma_jump, false))
  on conflict (symbol_id, event_date, rule_version) do nothing;
  get diagnostics v_ins = row_count;
  drop table _ath_c; drop table _ath_b;
  return jsonb_build_object('year', p_year, 'inserted', v_ins, 'elim_history', v_hist, 'elim_post_range', v_post);
end $$;


--
-- Name: swing_build_liq(integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.swing_build_liq(p_year integer) RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    SET statement_timeout TO '1800s'
    AS $$
declare n int;
begin
  delete from swing_liq where year = p_year;
  insert into swing_liq(symbol_id, year, exchange, median_turnover, return_pct, turnover_rank)
  select q.symbol_id, p_year, q.exchange, q.mt, q.ret,
         percent_rank() over (partition by q.exchange order by q.mt asc nulls first)
  from (select d.symbol_id, s.exchange,
          percentile_cont(0.5) within group (order by d.close * d.volume) mt,
          ((array_agg(d.adj_close order by d.date desc))[1] / nullif((array_agg(d.adj_close order by d.date))[1], 0) - 1) * 100 ret
        from daily_bars d join symbols s on s.id = d.symbol_id
        where s.exchange in ('US','IS') and s.type = 'hisse' and d.date between make_date(p_year,1,1) and make_date(p_year,12,31)
        group by 1, 2) q
  where q.ret is not null;
  get diagnostics n = row_count;
  return jsonb_build_object('year', p_year, 'rows', n);
end $$;


--
-- Name: swing_build_pecbo(integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.swing_build_pecbo(p_year integer) RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    SET statement_timeout TO '1800s'
    AS $$
-- ATHunter build_pecbo_events_v6 birebir mantık; kaynak tablolar TradeLab (daily_bars, symbols, events, swing_splits). Parametreler aktif PECBO kural setinden.
declare P jsonb; v_rv text; v_start date; v_end date; v_ins integer; v_b double precision; v_nb int;
  p_min_gap numeric; p_max_wait int; p_short_max int; p_ema_tol numeric; p_min_rvol numeric; p_atr_mult numeric; p_atr_len int; p_min_price numeric;
  p_min_vol_mult numeric; p_min_dollar_vol numeric; p_ema_len int; p_ema_warmup int; p_min_gap_close numeric; p_close_pos numeric; p_req_ph boolean;
  p_base_min_bars int; p_base_max_range_atr numeric; p_base_tol numeric; p_min_body numeric; p_kol2_break text; p_gap_fill_tol numeric; p_kol2_require_base boolean;
begin
  select version, params into v_rv, P from swing_rule_sets where setup = 'PECBO' and is_active;
  p_min_gap := coalesce((P->>'min_gap')::numeric, 0.03); p_max_wait := coalesce((P->>'max_wait')::int, 30); p_short_max := coalesce((P->>'short_max')::int, 5);
  p_ema_tol := coalesce((P->>'ema_tol')::numeric, 0.08); p_min_rvol := coalesce((P->>'min_rvol')::numeric, 0.75); p_atr_mult := coalesce((P->>'atr_mult')::numeric, 1.5);
  p_atr_len := coalesce((P->>'atr_len')::int, 14); p_min_price := coalesce((P->>'min_price')::numeric, 2); p_min_vol_mult := coalesce((P->>'min_vol_mult')::numeric, 2);
  p_min_dollar_vol := coalesce((P->>'min_dollar_vol')::numeric, 5000000); p_ema_len := coalesce((P->>'ema_len')::int, 20); p_ema_warmup := coalesce((P->>'ema_warmup')::int, 60);
  p_min_gap_close := coalesce((P->>'min_gap_close')::numeric, 0.02); p_close_pos := coalesce((P->>'close_pos')::numeric, 0.65);
  p_req_ph := coalesce((P->>'require_gap_above_prev_high')::boolean, true); p_base_min_bars := coalesce((P->>'base_min_bars')::int, 2);
  p_base_max_range_atr := coalesce((P->>'base_max_range_atr')::numeric, 1.5); p_base_tol := coalesce((P->>'base_tol')::numeric, 0.5);
  p_min_body := coalesce((P->>'min_body')::numeric, 0.35); p_kol2_break := coalesce(P->>'kol2_break', 'prev_high'); p_gap_fill_tol := coalesce((P->>'gap_fill_tol')::numeric, 0.01);
  p_kol2_require_base := coalesce((P->>'kol2_require_base')::boolean, false);

  v_start := greatest(make_date(p_year,1,1), date '2010-07-01');
  v_end   := make_date(p_year,12,31);
  v_b := 1 - 2.0 / (p_ema_len + 1);
  v_nb := greatest(p_base_min_bars, 1);
  if v_start > v_end then return jsonb_build_object('year', p_year, 'skipped', true); end if;
  delete from swing_pecbo_raw where gap_year = p_year and rule_version = v_rv;

  with px as (
    select p.symbol_id, s.code, p.date, p.close::float8 as raw_close, p.volume,
           p.open::float8 * coalesce(p.adj_close, p.close)::float8 / p.close::float8 as o,
           coalesce(p.high, p.close)::float8 * coalesce(p.adj_close, p.close)::float8 / p.close::float8 as h,
           coalesce(p.low, p.close)::float8 * coalesce(p.adj_close, p.close)::float8 / p.close::float8 as l,
           coalesce(p.adj_close, p.close)::float8 as c,
           row_number() over (partition by p.symbol_id order by p.date) as rn
    from daily_bars p join symbols s on s.id = p.symbol_id
    where s.exchange = 'US' and s.type = 'hisse'
      and p.date between v_start - 200 and v_end + 60
      and p.close > 0 and p.open is not null
  ),
  feat0 as (
    select px.*,
      lag(c) over w as prev_c, lag(h) over w as prev_hh, lag(raw_close) over w as prev_raw, lag(date) over w as prev_date,
      avg(volume) over w50 as avg_vol50, avg(raw_close * volume) over w50 as avg_dv50, count(*) over w50 as n50
    from px
    window w as (partition by symbol_id order by date),
           w50 as (partition by symbol_id order by date rows between 50 preceding and 1 preceding)
  ),
  feat1 as (
    select f.*, avg(greatest(h - l, abs(h - prev_c), abs(l - prev_c))) over wa as atr, count(prev_c) over wa as atr_n
    from feat0 f window wa as (partition by symbol_id order by rn rows between p_atr_len - 1 preceding and current row)
  ),
  feat as (
    select f.*,
      max(h - l) over wb as b_maxr, min(h - l) over wb as b_minr, max(h) over wb as b_top,
      lag(atr) over (partition by symbol_id order by rn) as b_atr,
      lag(atr_n) over (partition by symbol_id order by rn) as b_atr_n,
      lag(date, v_nb) over (partition by symbol_id order by rn) as b_start,
      max(h - l) over we as e_maxr, min(h - l) over we as e_minr, max(h) over we as e_top,
      lag(date, v_nb - 1) over (partition by symbol_id order by rn) as e_start
    from feat1 f
    window wb as (partition by symbol_id order by rn rows between v_nb preceding and 1 preceding),
           we as (partition by symbol_id order by rn rows between v_nb - 1 preceding and current row)
  ),
  gaps as (
    select f.symbol_id, f.code, f.date as gap_date, f.rn, f.prev_c as prev_close,
           f.o / f.prev_c - 1 as gap_pct, f.volume::numeric / nullif(f.avg_vol50, 0) as vol_mult
    from feat f
    where f.date between v_start and v_end
      and f.n50 = 50 and f.rn > p_ema_warmup and f.volume > 0 and f.prev_raw >= p_min_price
      and f.o >= f.prev_c * (1 + p_min_gap)
      and f.c >= f.prev_c * (1 + p_min_gap_close)
      and (not p_req_ph or (f.o > f.prev_hh and f.c > f.prev_hh))
      and f.volume >= p_min_vol_mult * f.avg_vol50
      and f.avg_dv50 >= p_min_dollar_vol
      and not exists (select 1 from swing_splits sp where sp.symbol_id = f.symbol_id and sp.split_date between f.date - 3 and f.date + 3)
      and exists (select 1 from events ec where ec.symbol_id = f.symbol_id and ec.event_type = 'bilanço'
        and ((ec.event_time = 'seans öncesi' and ec.event_date = f.date)
          or (ec.event_time = 'kapanış sonrası' and ec.event_date = f.prev_date)
          or (ec.event_time = 'bilinmiyor' and ec.event_date in (f.date, f.prev_date))))
  ),
  win as (
    select g.symbol_id, g.code, g.gap_date, g.prev_close, g.gap_pct, g.vol_mult,
           x.rn, x.rn - g.rn as k, x.rn - (g.rn - p_ema_warmup) as j,
           x.date, x.o, x.h, x.l, x.c, x.volume, x.avg_vol50, x.prev_hh, x.atr, x.atr_n,
           x.b_maxr, x.b_minr, x.b_top, x.b_atr, x.b_atr_n, x.b_start,
           x.e_maxr, x.e_minr, x.e_top, x.e_start,
           (x.rn - g.rn - v_nb + 1 >= 1 and x.atr_n = p_atr_len and x.e_maxr > 0
             and x.e_maxr <= p_base_max_range_atr * x.atr
             and (x.e_maxr - x.e_minr) / x.e_maxr <= p_base_tol) as e_valid
    from gaps g join feat x on x.symbol_id = g.symbol_id and x.rn between g.rn - p_ema_warmup and g.rn + p_max_wait
  ),
  ema as (
    select w.*,
      (power(v_b, j) * (first_value(c::double precision) over wg
        + (1 - v_b) * sum(case when j >= 1 then c::double precision * power(v_b, -j) else 0 end) over wg))::numeric as ema20,
      max(case when e_valid then k end) over (partition by symbol_id, gap_date order by j rows between unbounded preceding and 1 preceding) as lastb_k
    from win w
    window wg as (partition by symbol_id, gap_date order by j rows between unbounded preceding and current row)
  ),
  s1 as (
    select e.*,
      (e.k - v_nb >= 1 and e.b_atr_n = p_atr_len and e.b_maxr > 0
        and e.b_maxr <= p_base_max_range_atr * e.b_atr
        and (e.b_maxr - e.b_minr) / e.b_maxr <= p_base_tol
        and e.c > e.b_top) as base_ok
    from ema e
    where e.k >= 1 and e.k <= p_max_wait
      and e.c > e.o and e.h > e.l
      and (e.c - e.l) >= p_close_pos * (e.h - e.l)
      and abs(e.c - e.o) / (e.h - e.l) >= p_min_body
  ),
  cand as (
    select s1.*, 'kisa_kons'::text as branch, 1 as pri from s1 where base_ok and k - v_nb <= p_short_max
    union all
    select s1.*, 'ema20', 2 from s1
    where l <= ema20 * (1 + p_ema_tol) and volume >= p_min_rvol * avg_vol50
      and case when p_kol2_break = 'base_top' then base_ok else c > prev_hh end
      and (not p_kol2_require_base or lastb_k is not null)
  ),
  firstbreak as (
    select symbol_id, gap_date, min(k) as bk from win where k >= 0 and l < prev_close * (1 - p_gap_fill_tol) group by 1, 2
  ),
  trig as (
    select distinct on (c.symbol_id, c.gap_date) c.* from cand c
    left join firstbreak fb on fb.symbol_id = c.symbol_id and fb.gap_date = c.gap_date
    where fb.bk is null or fb.bk >= c.k
    order by c.symbol_id, c.gap_date, c.k, c.pri
  )
  insert into swing_pecbo_raw (symbol_id, code, gap_date, gap_year, prev_close, gap_pct, volume_mult,
    cons_start_date, trigger_date, entry_close, stop_price, stop_pct, atr14, avwap_at_trigger, cons_high, cons_days,
    rule_version, trigger_branch, ema20_at_trigger)
  select t.symbol_id, t.code, t.gap_date, p_year, t.prev_close, t.gap_pct, t.vol_mult,
    case when p_kol2_require_base and t.branch = 'ema20' then lb.e_start when t.base_ok then t.b_start end,
    t.date, t.c,
    t.c - p_atr_mult * t.atr, (t.c - p_atr_mult * t.atr) / t.c - 1, case when t.atr_n = p_atr_len then t.atr end,
    av.avwap,
    case when p_kol2_require_base and t.branch = 'ema20' then lb.e_top when t.base_ok then t.b_top end,
    case when p_kol2_require_base and t.branch = 'ema20' then v_nb when t.base_ok then v_nb end,
    v_rv, t.branch, t.ema20
  from trig t
  left join win lb on p_kol2_require_base and t.branch = 'ema20'
    and lb.symbol_id = t.symbol_id and lb.gap_date = t.gap_date and lb.k = t.lastb_k
  left join lateral (
    select sum((x.h + x.l + x.c) / 3 * x.volume) / nullif(sum(x.volume), 0) as avwap
    from win x where x.symbol_id = t.symbol_id and x.gap_date = t.gap_date and x.k between 0 and t.k
  ) av on true
  on conflict (symbol_id, gap_date, rule_version) do nothing;
  get diagnostics v_ins = row_count;
  return jsonb_build_object('year', p_year, 'rule_version', v_rv, 'inserted', v_ins);
end $$;


--
-- Name: swing_build_splits(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.swing_build_splits() RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    SET statement_timeout TO '1800s'
    AS $$
declare n int;
begin
  truncate swing_splits;
  insert into swing_splits(symbol_id, split_date, ratio)
  select symbol_id, date, round((r / pr)::numeric, 4) from (
    select symbol_id, date, adj_close::float8 / close::float8 r, lag(adj_close::float8 / close::float8) over (partition by symbol_id order by date) pr
    from daily_bars where close > 0 and adj_close > 0) x
  where pr > 0 and abs(ln(r / pr)) > ln(1.25);
  get diagnostics n = row_count;
  return jsonb_build_object('splits', n);
end $$;


--
-- Name: swing_build_step(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.swing_build_step() RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    SET statement_timeout TO '1800s'
    AS $$
declare q record; r jsonb;
begin
  if not pg_try_advisory_xact_lock(778899) then return jsonb_build_object('status','busy'); end if;
  select * into q from swing_build_queue b where b.status = 'bekliyor'
      and not (b.task in ('pecbo','refresh') and exists (select 1 from jobs j where j.kind = 'earnings' and j.status in ('bekliyor','çalışıyor')))
      order by b.id limit 1;
  if q is null then return jsonb_build_object('status','idle'); end if;
  update swing_build_queue set status = 'çalışıyor', started_at = now() where id = q.id;
  begin
    r := case q.task
      when 'splits' then swing_build_splits()
      when 'liq' then swing_build_liq(q.year)
      when 'ath' then swing_build_ath(q.year)
      when 'pecbo' then swing_build_pecbo(q.year)
      when 'refresh' then swing_refresh_events()
      else jsonb_build_object('error','bilinmeyen görev') end;
    update swing_build_queue set status = 'bitti', result = r, finished_at = now() where id = q.id;
  exception when others then
    update swing_build_queue set status = 'hata', error = sqlerrm, finished_at = now() where id = q.id;
  end;
  return jsonb_build_object('id', q.id, 'task', q.task, 'year', q.year, 'result', r);
end $$;


--
-- Name: swing_list_eligible(text, text, text, text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.swing_list_eligible(p_code text, p_name text, p_exchange text, p_venue text) RETURNS boolean
    LANGUAGE sql IMMUTABLE
    AS $_$
  select coalesce(p_name, '') !~* '(\mADR\M|\mADS\M|American Depositary|New York Registry|Depositary)'
     and coalesce(p_name, '') !~* '\m(warrants?|wts?|units?|rights?|preferred|pfd)\M'
     and coalesce(p_code, '') !~ '-(W|WS|U|R|P[A-Z]*)(-[A-Z]+)?$'
     and coalesce(p_code, '') !~ '\.(W|WS|U)$'
     and (p_exchange <> 'US' or p_venue in ('NYSE','NASDAQ','AMEX','NYSE MKT','BATS','NYSE ARCA'))
$_$;


--
-- Name: swing_refresh_events(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.swing_refresh_events() RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    SET statement_timeout TO '1800s'
    AS $$
declare v_ath_ver text; v_pe_ver text; v_moved int := 0; v_del int := 0; v_ath int; v_pe int;
begin
  select version into v_ath_ver from swing_rule_sets where setup = 'ATH' and is_active;
  select version into v_pe_ver from swing_rule_sets where setup = 'PECBO' and is_active;

  insert into swing_events (setup, exchange, symbol_id, code, event_date, trigger_date, params)
  select 'ATH', a.exchange, a.symbol_id, a.code, a.event_date, null,
         jsonb_build_object('year', extract(year from a.event_date)::int, 'industry', coalesce(f.gic_industry, f.industry, s.industry),
           'prev_peak_close', a.prev_peak_close, 'prev_peak_date', a.prev_peak_date, 'months_since', a.months_since,
           'since_class', case when a.months_since < 12 then '6to12' when a.months_since < 24 then '12to24' else 'gt24' end,
           'rule_version', a.rule_version, 'base_depth_pct', a.base_depth_pct, 'break_margin_pct', a.break_margin_pct, 'rvol', a.rvol,
           'close_pos', a.close_pos, 'sma50_dist_pct', a.sma50_dist_pct, 'earnings_near', a.earnings_near, 'catalyst', a.catalyst)
  from swing_ath_raw a join symbols s on s.id = a.symbol_id left join fund_snapshot f on f.symbol_id = a.symbol_id
  where a.rule_version = v_ath_ver
  on conflict (setup, exchange, code, event_date) do update set symbol_id = excluded.symbol_id, params = excluded.params;

  insert into swing_events as ce (setup, exchange, symbol_id, code, event_date, trigger_date, params)
  select 'PECBO', s.exchange, b.symbol_id, b.code, b.gap_date, b.trigger_date,
         jsonb_build_object('gap_pct', b.gap_pct, 'volume_mult', b.volume_mult, 'prev_close', b.prev_close,
           'cons_start_date', b.cons_start_date, 'entry_close', b.entry_close, 'stop_price', b.stop_price,
           'stop_pct', b.stop_pct, 'avwap_at_trigger', b.avwap_at_trigger, 'cons_high', b.cons_high,
           'cons_days', b.cons_days, 'rule_version', b.rule_version, 'trigger_branch', b.trigger_branch, 'ema20_at_trigger', b.ema20_at_trigger,
           'catalyst', 'bilanco', 'pre_er_pct', round(pe.pct::numeric, 2),
           'pre_er_class', case when pe.pct is null then null when pe.pct > 10 then 'Yükseliş' when pe.pct < -10 then 'Düşüş' else 'Yatay' end,
           'cons_class', case when b.cons_days is null then null when b.cons_days < 5 then 'Kısa' else 'Uzun' end,
           'gap_class', case when b.gap_pct is null then null when b.gap_pct < 0.05 then 'lt5' when b.gap_pct <= 0.10 then '5to10' else 'gt10' end)
  from swing_pecbo_raw b join symbols s on s.id = b.symbol_id
  left join lateral (
    select ((max(x.ac) filter (where x.rn = 1) / nullif(max(x.ac) filter (where x.rn = 64), 0) - 1) * 100)::numeric as pct
    from (select p.adj_close as ac, row_number() over (order by p.date desc) as rn
          from daily_bars p where p.symbol_id = b.symbol_id and p.date < b.gap_date order by p.date desc limit 64) x
  ) pe on true
  where b.rule_version = v_pe_ver
  on conflict (setup, exchange, code, event_date) do update
    set symbol_id = excluded.symbol_id, trigger_date = excluded.trigger_date,
        params = excluded.params || case
          when ce.trigger_date is distinct from excluded.trigger_date and exists (select 1 from swing_labels l where l.event_id = ce.id)
            then jsonb_build_object('trigger_changed', true, 'prev_trigger_date', ce.trigger_date)
          else '{}'::jsonb end;

  create temp table _stale on commit drop as
  select c.id, c.setup, exists (select 1 from swing_labels l where l.event_id = c.id) as labeled
  from swing_events c
  where (c.setup = 'ATH' and not exists (select 1 from swing_ath_raw a where a.rule_version = v_ath_ver and a.symbol_id = c.symbol_id and a.event_date = c.event_date))
     or (c.setup = 'PECBO' and not exists (select 1 from swing_pecbo_raw b where b.rule_version = v_pe_ver and b.symbol_id = c.symbol_id and b.gap_date = c.event_date));
  update swing_events c set setup = s.setup || '_ESKI' from _stale s where s.id = c.id and s.labeled
    and not exists (select 1 from swing_events x where x.setup = s.setup || '_ESKI' and x.exchange = c.exchange and x.code = c.code and x.event_date = c.event_date);
  get diagnostics v_moved = row_count;
  delete from swing_events c using _stale s where s.id = c.id and not s.labeled;
  get diagnostics v_del = row_count;

  select count(*) filter (where setup='ATH'), count(*) filter (where setup='PECBO') into v_ath, v_pe from swing_events;
  return jsonb_build_object('ath', v_ath, 'pecbo', v_pe, 'moved_labeled', v_moved, 'deleted_unlabeled', v_del);
end $$;


--
-- Name: symbol_stats_refresh(integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.symbol_stats_refresh(p_symbol integer) RETURNS void
    LANGUAGE sql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
  insert into symbol_stats(symbol_id, first_date, last_date, n_bars, suspect, warn)
  select p_symbol, min(date), max(date), count(*),
    (select count(*) from dq_flags where symbol_id=p_symbol and severity='şüpheli'),
    (select count(*) from dq_flags where symbol_id=p_symbol and severity='uyarı')
  from daily_bars where symbol_id=p_symbol
  on conflict (symbol_id) do update set first_date=excluded.first_date, last_date=excluded.last_date, n_bars=excluded.n_bars,
    suspect=excluded.suspect, warn=excluded.warn, updated_at=now() $$;


--
-- Name: t150_sim(text, double precision); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.t150_sim(p_strat text, p_cost double precision) RETURNS void
    LANGUAGE plpgsql
    SET statement_timeout TO '0'
    AS $$
declare d date; cash float8 := 1; eqv float8; c record; sz float8; n int; b record; h float8 := p_cost/2;
begin
 create temp table if not exists pos(tid bigint, symbol_id bigint, exit_date date, val float8, last_px float8) on commit drop;
 truncate pos;
 delete from t150_eq where strat=p_strat and cost=p_cost;
 for d in select date from daily_bars where symbol_id=69834 and date between '2013-07-01' and '2026-11-14' order by date loop
   update pos p set val = p.val * x.adj_close / p.last_px, last_px = x.adj_close
     from daily_bars x where x.symbol_id=p.symbol_id and x.date=d and x.adj_close>0;
   select coalesce(sum(val),0) into eqv from pos where exit_date<=d;
   cash := cash + eqv*(1-h);
   delete from pos where exit_date<=d;
   select count(*), coalesce(sum(val),0) into n, eqv from pos;
   eqv := eqv + cash;
   for c in select t.id, t.symbol_id, t.exit_date from t150_tr2 t where t.entry_date=d and (p_strat='u' or t.sig)
            order by case when p_strat='f' then -t.ear else 0 end, md5(t.id::text) loop
     exit when n>=30;
     sz := least(eqv/30, cash);
     exit when sz <= 1e-9;
     select open, close, adj_close into b from daily_bars where symbol_id=c.symbol_id and date=d;
     continue when b.open is null or b.open<=0 or b.close<=0 or b.adj_close<=0;
     insert into pos values (c.id, c.symbol_id, c.exit_date, sz*(1-h)*b.close/b.open, b.adj_close);
     cash := cash - sz; n := n+1;
   end loop;
   select count(*), coalesce(sum(val),0) into n, eqv from pos;
   insert into t150_eq values (p_strat, p_cost, d, cash+eqv, eqv/(cash+eqv), n);
 end loop;
 insert into runner_settings(key,value,updated_at) values('t150_'||p_strat||'_'||p_cost, now()::text, now()) on conflict (key) do update set value=excluded.value, updated_at=now();
end $$;


--
-- Name: t151_sim(text, double precision); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.t151_sim(p_strat text, p_cost double precision) RETURNS void
    LANGUAGE plpgsql
    SET statement_timeout TO '0'
    AS $$
declare d date; cash float8 := 1; eqv float8; c record; sz float8; n int; b record; h float8 := p_cost/2;
begin
 create temp table if not exists pos(tid bigint, symbol_id bigint, exit_date date, val float8, last_px float8) on commit drop;
 truncate pos;
 delete from t150_eq where strat=p_strat and cost=p_cost;
 for d in select date from daily_bars where symbol_id=69834 and date between '2013-07-01' and '2026-11-14' order by date loop
   update pos p set val = p.val * x.adj_close / p.last_px, last_px = x.adj_close
     from daily_bars x where x.symbol_id=p.symbol_id and x.date=d and x.adj_close>0;
   select coalesce(sum(val),0) into eqv from pos where exit_date<=d;
   cash := cash + eqv*(1-h);
   delete from pos where exit_date<=d;
   select count(*), coalesce(sum(val),0) into n, eqv from pos;
   eqv := eqv + cash;
   for c in select t.id, t.symbol_id, t.exit_date from t151_tr2 t where t.entry_date=d and (p_strat='su' or t.sig)
            order by case when p_strat='sf' then -t.ear else 0 end, md5(t.id::text) loop
     exit when n>=30;
     sz := least(eqv/30, cash);
     exit when sz <= 1e-9;
     select open, close, adj_close into b from daily_bars where symbol_id=c.symbol_id and date=d;
     continue when b.open is null or b.open<=0 or b.close<=0 or b.adj_close<=0;
     insert into pos values (c.id, c.symbol_id, c.exit_date, sz*(1-h)*b.close/b.open, b.adj_close);
     cash := cash - sz; n := n+1;
   end loop;
   select count(*), coalesce(sum(val),0) into n, eqv from pos;
   insert into t150_eq values (p_strat, p_cost, d, cash+eqv, eqv/(cash+eqv), n);
 end loop;
 insert into runner_settings(key,value,updated_at) values('t151_'||p_strat||'_'||p_cost, now()::text, now()) on conflict (key) do update set value=excluded.value, updated_at=now();
end $$;


--
-- Name: t152_sim(text, double precision); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.t152_sim(p_strat text, p_cost double precision) RETURNS void
    LANGUAGE plpgsql
    SET statement_timeout TO '0'
    AS $$
declare d date; cash float8 := 1; eqv float8; c record; sz float8; n int; b record; h float8 := p_cost/2;
begin
 create temp table if not exists pos(tid bigint, symbol_id bigint, exit_date date, val float8, last_px float8) on commit drop;
 truncate pos;
 delete from t150_eq where strat=p_strat and cost=p_cost;
 for d in select date from daily_bars where symbol_id=69834 and date between '2013-07-01' and '2026-11-14' order by date loop
   update pos p set val = p.val * x.adj_close / p.last_px, last_px = x.adj_close
     from daily_bars x where x.symbol_id=p.symbol_id and x.date=d and x.adj_close>0;
   select coalesce(sum(val),0) into eqv from pos where exit_date<=d;
   cash := cash + eqv*(1-h);
   delete from pos where exit_date<=d;
   select count(*), coalesce(sum(val),0) into n, eqv from pos;
   eqv := eqv + cash;
   for c in select t.id, t.symbol_id, t.exit_date from t152_tr2 t where t.entry_date=d and (p_strat='mu' or t.sig)
            order by case when p_strat='mf' then -t.ear else 0 end, md5(t.id::text) loop
     exit when n>=30;
     sz := least(eqv/30, cash);
     exit when sz <= 1e-9;
     select open, close, adj_close into b from daily_bars where symbol_id=c.symbol_id and date=d;
     continue when b.open is null or b.open<=0 or b.close<=0 or b.adj_close<=0;
     insert into pos values (c.id, c.symbol_id, c.exit_date, sz*(1-h)*b.close/b.open, b.adj_close);
     cash := cash - sz; n := n+1;
   end loop;
   select count(*), coalesce(sum(val),0) into n, eqv from pos;
   insert into t150_eq values (p_strat, p_cost, d, cash+eqv, eqv/(cash+eqv), n);
 end loop;
 insert into runner_settings(key,value,updated_at) values('t152_'||p_strat||'_'||p_cost, now()::text, now()) on conflict (key) do update set value=excluded.value, updated_at=now();
end $$;


--
-- Name: t51_step(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.t51_step() RETURNS integer
    LANGUAGE plpgsql
    AS $$ declare yy int; begin
 select y into yy from t51_todo order by y limit 1 for update skip locked; if yy is null then return 0; end if;
 perform t51_year(yy); delete from t51_todo where y=yy; return 1; end $$;


--
-- Name: t51_year(integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.t51_year(y integer) RETURNS integer
    LANGUAGE plpgsql
    AS $$
declare rc int;
begin
insert into t51_m
with sy as (
  select l.symbol_id from us_liq_year l join us_universe u on u.symbol_id=l.symbol_id and u.dahil
  where l.yr=y and l.traded>=0.5*l.days and l.med_nom>=100000
  and l.symbol_id not in (select drop_id from us_dup_pairs where keep and drop_id is not null)),
b as (select d.symbol_id, d.date, d.adj_close a, d.close c from daily_bars d join sy using(symbol_id)
  where d.date between make_date(y-1,1,1) and make_date(y+1,2,15) and d.adj_close>0),
r as (select *, ln(a/lag(a) over(partition by symbol_id order by date)) lr,
  (lead(date) over(partition by symbol_id order by date) is null or date_trunc('month',lead(date) over(partition by symbol_id order by date))<>date_trunc('month',date)) ism from b),
v as (select symbol_id,date,a,c, stddev(lr) over w sd, count(lr) over w nobs, ism from r window w as (partition by symbol_id order by date rows 251 preceding)),
m as (select symbol_id,date,a,c,sd,nobs, lead(a) over(partition by symbol_id order by date) a_next, lead(date) over(partition by symbol_id order by date) d_next from v where ism)
select symbol_id, date, c, sd, case when d_next < (date_trunc('month',date)+interval '2 month')::date then ln(a_next/a) end
from m where extract(year from date)=y and nobs>=200 and date < date_trunc('month', now())::date - 1;
get diagnostics rc=row_count; return rc; end $$;


--
-- Name: t53_step(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.t53_step() RETURNS integer
    LANGUAGE plpgsql
    AS $$ declare yy int; begin
 select y into yy from t53_todo order by y limit 1 for update skip locked; if yy is null then return 0; end if;
 perform t53_year(yy); delete from t53_todo where y=yy; return 1; end $$;


--
-- Name: t53_year(integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.t53_year(y integer) RETURNS integer
    LANGUAGE plpgsql
    AS $$
declare rc int;
begin
insert into t53_max
with sy as (select distinct symbol_id from t51_m where me between make_date(y,1,1) and make_date(y,12,31)),
b as (select d.symbol_id, d.date, d.adj_close a from daily_bars d join sy using(symbol_id)
  where d.date between make_date(y-1,12,15) and make_date(y,12,31) and d.adj_close>0),
r as (select symbol_id, date, a/lag(a) over(partition by symbol_id order by date)-1 rr from b)
select symbol_id, date_trunc('month',date)::date, max(rr), count(rr) from r where date>=make_date(y,1,1) and rr is not null group by 1,2;
get diagnostics rc=row_count; return rc; end $$;


--
-- Name: t57_step(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.t57_step() RETURNS integer
    LANGUAGE plpgsql
    AS $$ declare yy int; begin
 select y into yy from t57_todo order by y limit 1 for update skip locked; if yy is null then return 0; end if;
 perform t57_year(yy); delete from t57_todo where y=yy; return 1; end $$;


--
-- Name: t57_year(integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.t57_year(y integer) RETURNS integer
    LANGUAGE plpgsql
    AS $$
declare nrow int;
begin
  create temp table _b on commit drop as
  with b as (select d.symbol_id, d.date, d.open*d.adj_close/d.close o, d.high*d.adj_close/d.close h, d.low*d.adj_close/d.close l, d.adj_close c, d.close rawc
             from daily_bars d join (select distinct symbol_id from n_sym) m using(symbol_id)
             where d.date between make_date(y-1,10,1) and make_date(y+1,3,1) and d.close>0 and d.adj_close>0 and d.low>0 and d.open>0),
  b2 as (select *, row_number() over w rn, greatest(h-l, abs(h-lag(c) over w), abs(l-lag(c) over w))/c trp from b window w as (partition by symbol_id order by date))
  select *, avg(trp) over (partition by symbol_id order by date rows 13 preceding) atrp from b2;
  create index on _b(symbol_id, rn);
  insert into t57_res
  with e as (select symbol_id, date d, rn, c c0, rawc, atrp from _b where extract(year from date)=y and abs(hashtext(symbol_id::text||date::text)) % 100 = 0 and rawc>=5 and date < '2026-09-15'),
  ok as (select e.* from e where (select count(*) from _b b where b.symbol_id=e.symbol_id and b.rn between e.rn+1 and e.rn+20)=20),
  s as (select * from (values ('yok',null::float,null::float),('-%3',0.03,null),('-%5',0.05,null),('-%8',0.08,null),('-%10',0.10,null),('-%15',0.15,null),('1 ATR',null,1.0),('2 ATR',null,2.0),('3 ATR',null,3.0)) v(stop,p,k)),
  x as (select ok.symbol_id, ok.d, ok.rn, ok.c0, s.stop, case when s.p is not null then ok.c0*(1-s.p) when s.k is not null then ok.c0*(1-s.k*ok.atrp) end sp from ok cross join s),
  f as (select x.*, (select min(b.rn) from _b b where b.symbol_id=x.symbol_id and b.rn between x.rn+1 and x.rn+20 and x.sp is not null and b.l <= x.sp) hrn from x)
  select f.symbol_id, f.d, f.stop,
    case when f.hrn is null then ln((select b.c from _b b where b.symbol_id=f.symbol_id and b.rn=f.rn+20)/f.c0)
         else ln(least((select b.o from _b b where b.symbol_id=f.symbol_id and b.rn=f.hrn), f.sp)/f.c0) end,
    f.hrn - f.rn
  from f;
  get diagnostics nrow=row_count; return nrow;
end $$;


--
-- Name: t58_step(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.t58_step() RETURNS integer
    LANGUAGE plpgsql
    AS $$ declare yy int; begin
 select y into yy from t58_todo order by y limit 1 for update skip locked; if yy is null then return 0; end if;
 perform t58_year(yy); delete from t58_todo where y=yy; return 1; end $$;


--
-- Name: t58_year(integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.t58_year(y integer) RETURNS integer
    LANGUAGE plpgsql
    AS $$
declare nrow int;
begin
  create temp table _b on commit drop as
  with b as (select d.symbol_id, d.date, d.open*d.adj_close/d.close o, d.high*d.adj_close/d.close h, d.low*d.adj_close/d.close l, d.adj_close c, d.close rawc
             from daily_bars d join (select distinct symbol_id from n_sym) m using(symbol_id)
             where d.date between make_date(y-1,10,1) and make_date(y+1,3,1) and d.close>0 and d.adj_close>0 and d.low>0 and d.open>0),
  b2 as (select *, row_number() over w rn, greatest(h-l, abs(h-lag(c) over w), abs(l-lag(c) over w))/c trp from b window w as (partition by symbol_id order by date))
  select *, avg(trp) over (partition by symbol_id order by date rows 13 preceding) atrp from b2;
  create index on _b(symbol_id, rn);
  create temp table _ok on commit drop as
  with e as (select symbol_id, date d, rn, c c0, rawc, atrp from _b where extract(year from date)=y and abs(hashtext(symbol_id::text||date::text)) % 100 = 0 and rawc>=5 and date < '2026-09-15')
  select e.* from e where (select count(*) from _b b where b.symbol_id=e.symbol_id and b.rn between e.rn+1 and e.rn+20)=20;
  insert into t58_atr select symbol_id, d, atrp from _ok on conflict do nothing;
  insert into t57_res
  with s as (select * from (values ('4 ATR',4.0),('5 ATR',5.0),('6 ATR',6.0),('8 ATR',8.0)) v(stop,k)),
  x as (select ok.symbol_id, ok.d, ok.rn, ok.c0, s.stop, ok.c0*(1-s.k*ok.atrp) sp from _ok ok cross join s),
  f as (select x.*, (select min(b.rn) from _b b where b.symbol_id=x.symbol_id and b.rn between x.rn+1 and x.rn+20 and b.l <= x.sp) hrn from x)
  select f.symbol_id, f.d, f.stop,
    case when f.hrn is null then ln((select b.c from _b b where b.symbol_id=f.symbol_id and b.rn=f.rn+20)/f.c0)
         else ln(least((select b.o from _b b where b.symbol_id=f.symbol_id and b.rn=f.hrn), f.sp)/f.c0) end,
    f.hrn - f.rn
  from f on conflict do nothing;
  get diagnostics nrow=row_count; return nrow;
end $$;


--
-- Name: t59_build(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.t59_build() RETURNS void
    LANGUAGE plpgsql
    AS $$
begin
 drop table if exists t59_bb;
 create table t59_bb as
 with b as (select date, open o, high h, low l, close c from daily_bars where symbol_id=50659 and date>='1964-10-01' and high>low),
 b2 as (select *, row_number() over w rn, greatest(h-l, abs(h-lag(c) over w), abs(l-lag(c) over w))/c trp from b window w as (order by date))
 select *, avg(trp) over (order by date rows 13 preceding) atrp from b2;
 create unique index on t59_bb(rn);
 drop table if exists t59_res;
 create table t59_res as
 with e as (select * from t59_bb where date>='1965-01-01' and rn + 20 <= (select max(rn) from t59_bb)),
 s as (select * from (values ('yok',null::float,null::float),('-%3',0.03,null),('-%5',0.05,null),('-%10',0.10,null),('-%15',0.15,null),('1 ATR',null,1.0),('2 ATR',null,2.0),('3 ATR',null,3.0),('4 ATR',null,4.0),('5 ATR',null,5.0)) v(stop,p,k)),
 x as (select e.date d, e.rn, e.c c0, e.atrp, s.stop, case when s.p is not null then e.c*(1-s.p) when s.k is not null then e.c*(1-s.k*e.atrp) end sp from e cross join s),
 f as (select x.*, (select min(b.rn) from t59_bb b where b.rn between x.rn+1 and x.rn+20 and x.sp is not null and b.l <= x.sp) hrn from x)
 select f.d, f.stop, f.atrp,
  case when f.hrn is null then ln((select c from t59_bb where rn=f.rn+20)/f.c0) else ln(least((select o from t59_bb where rn=f.hrn), f.sp)/f.c0) end ret, f.hrn - f.rn hit
 from f;
end $$;


--
-- Name: t59_summ(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.t59_summ() RETURNS void
    LANGUAGE plpgsql
    AS $$
begin
 drop table if exists t59_q;
 create table t59_q as select a.stop, case when a.d<'1996-01-01' then 'ana' else 'kontrol' end per, a.d, a.ret, a.ret-b.ret df, a.hit,
   row_number() over(partition by a.stop, case when a.d<'1996-01-01' then 'ana' else 'kontrol' end order by a.d) i
 from t59_res a join t59_res b on b.d=a.d and b.stop='yok';
 create index on t59_q(stop, per, i);
 drop table if exists t59_sum;
 create table t59_sum as
 with m as (select stop, per, count(*) n, avg(ret) ort, avg(df) md, avg((hit is not null)::int) stp from t59_q group by 1,2),
 g as (select q1.stop, q1.per, k, sum((q1.df-m.md)*(q2.df-m.md)) gk from t59_q q1 join m using(stop,per) cross join generate_series(0,20) k join t59_q q2 on q2.stop=q1.stop and q2.per=q1.per and q2.i=q1.i-k group by 1,2,3),
 v as (select stop, per, sum(case when k=0 then gk else 2*(1-k/21.0)*gk end) s from g group by 1,2),
 w as (select stop, per, avg(ret) w1 from (select stop, per, ret, percent_rank() over(partition by stop, per order by ret) pr from t59_q) z where pr<=0.01 group by 1,2)
 select m.*, m.md/nullif(sqrt(greatest(v.s,0))/m.n,0) t, w.w1 from m join v using(stop,per) join w using(stop,per);
end $$;


--
-- Name: t61_step(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.t61_step() RETURNS integer
    LANGUAGE plpgsql
    AS $$ declare yy int; begin
 select y into yy from t61_todo order by y limit 1 for update skip locked; if yy is null then return 0; end if;
 perform t61_year(yy); delete from t61_todo where y=yy; return 1; end $$;


--
-- Name: t61_summ(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.t61_summ() RETURNS void
    LANGUAGE plpgsql
    AS $$
begin
 drop table if exists t61_tr;
 create table t61_tr as
 select symbol_id, (date_trunc('month',me) + interval '1 month')::date ym,
   sum(r_next) over (partition by symbol_id order by (extract(year from me)*12+extract(month from me))::int range between 12 preceding and 1 preceding) r12,
   count(r_next) over (partition by symbol_id order by (extract(year from me)*12+extract(month from me))::int range between 12 preceding and 1 preceding) n12
 from t51_m where me >= '2005-06-01';
 create index on t61_tr(symbol_id, ym);
 drop table if exists t61_m;
 create table t61_m as
 select r.ym, r.stop, case when tr.n12=12 then case when tr.r12<0 then 'düşüş' else 'yükseliş' end end trend, avg(r.r) r, count(*) n, avg((r.r>0)::int) kaz
 from t61_res r left join t61_tr tr on tr.symbol_id=r.symbol_id and tr.ym=r.ym
 group by r.ym, r.stop, 3;
end $$;


--
-- Name: t61_year(integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.t61_year(y integer) RETURNS integer
    LANGUAGE plpgsql
    AS $$
declare nrow int;
begin
  create temp table _b on commit drop as
  select d.symbol_id, d.date, date_trunc('month',d.date)::date ym, d.open*d.adj_close/d.close o, d.low*d.adj_close/d.close l, d.adj_close c, d.open rawo
  from daily_bars d join (select distinct symbol_id from n_sym) m using(symbol_id)
  join us_liq_year q on q.symbol_id=d.symbol_id and q.yr=y and q.traded>=0.5*q.days and q.med_nom>=100000
  where d.date between make_date(y,1,1) and make_date(y,12,31) and d.date>='2006-10-01' and d.date<'2026-10-01' and d.close>0 and d.adj_close>0 and d.open>0 and d.low>0;
  create temp table _m on commit drop as
  select symbol_id, ym, (array_agg(o order by date))[1] o0, (array_agg(rawo order by date))[1] rawo0, (array_agg(c order by date desc))[1] c1, min(date) d0 from _b group by 1,2;
  delete from _m where rawo0 < 5 or ym = date_trunc('month', now())::date;
  insert into t61_res
  with s as (select * from (values ('yok',null::float),('%1',0.01),('%3',0.03),('%5',0.05),('%10',0.10)) v(stop,p)),
  h as (select distinct on (b.symbol_id, b.ym, s.stop) b.symbol_id, b.ym, s.stop, least(b.o, m.o0*(1-s.p)) ex
        from _b b join _m m using(symbol_id, ym) cross join s where s.p is not null and b.l <= m.o0*(1-s.p) order by b.symbol_id, b.ym, s.stop, b.date)
  select m.symbol_id, m.ym, s.stop, coalesce(h.ex, m.c1)/m.o0 - 1, h.ex is not null
  from _m m cross join s left join h on h.symbol_id=m.symbol_id and h.ym=m.ym and h.stop=s.stop;
  get diagnostics nrow=row_count; return nrow;
end $$;


--
-- Name: t62_mc(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.t62_mc() RETURNS void
    LANGUAGE plpgsql
    AS $$
begin
 drop table if exists t62_pool;
 create table t62_pool as
 select case when d<'2016-01-01' then 'ana' else 'kontrol' end per,
   row_number() over (partition by case when d<'2016-01-01' then 'ana' else 'kontrol' end order by symbol_id, d) rn,
   max(ret) filter (where stop='yok') r0, max(ret) filter (where stop='-%5') r5, max(ret) filter (where stop='-%10') r10,
   max(ret) filter (where stop='-%15') r15, max(ret) filter (where stop='-%20') r20
 from t62_res group by symbol_id, d;
 create index on t62_pool(per, rn);
 perform setseed(0.42);
 drop table if exists t62_draw;
 create table t62_draw as
 select p.per, g.path, k.k, 1 + floor(random() * p.n)::int pick
 from (select per, count(*) n from t62_pool group by per) p cross join generate_series(1,10000) g(path) cross join generate_series(1,126) k(k);
 drop table if exists t62_paths;
 create table t62_paths as
 with j as (select d.per, d.path, d.k, p.r0, p.r5, p.r10, p.r15, p.r20 from t62_draw d join t62_pool p on p.per=d.per and p.rn=d.pick),
 c as (select per, path, k,
   sum(r0) over w c0, sum(r5) over w c5, sum(r10) over w c10, sum(r15) over w c15, sum(r20) over w c20
   from j window w as (partition by per, path order by k)),
 m as (select *, c0 - greatest(0, max(c0) over w) d0, c5 - greatest(0, max(c5) over w) d5, c10 - greatest(0, max(c10) over w) d10,
   c15 - greatest(0, max(c15) over w) d15, c20 - greatest(0, max(c20) over w) d20 from c window w as (partition by per, path order by k))
 select per, path,
  max(c0) filter (where k=126) f0, max(c5) filter (where k=126) f5, max(c10) filter (where k=126) f10, max(c15) filter (where k=126) f15, max(c20) filter (where k=126) f20,
  min(d0) dd0, min(d5) dd5, min(d10) dd10, min(d15) dd15, min(d20) dd20
 from m group by per, path;
end $$;


--
-- Name: t62_step(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.t62_step() RETURNS integer
    LANGUAGE plpgsql
    AS $$ declare yy int; begin
 select y into yy from t62_todo order by y limit 1 for update skip locked; if yy is null then return 0; end if;
 perform t62_year(yy); delete from t62_todo where y=yy; return 1; end $$;


--
-- Name: t62_year(integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.t62_year(y integer) RETURNS integer
    LANGUAGE plpgsql
    AS $$
declare nrow int;
begin
  create temp table _b on commit drop as
  with sy as (select l.symbol_id from us_liq_year l join us_universe u on u.symbol_id=l.symbol_id and u.dahil
              where l.yr=y and l.traded>=0.5*l.days and l.med_nom>=100000
              and l.symbol_id not in (select drop_id from us_dup_pairs where keep and drop_id is not null)),
  b as (select d.symbol_id, d.date, d.open*d.adj_close/d.close o, d.low*d.adj_close/d.close l, d.adj_close c, d.close rawc
        from daily_bars d join sy using(symbol_id)
        where d.date between make_date(y,1,1) and make_date(y+1,3,1) and d.close>0 and d.adj_close>0 and d.low>0 and d.open>0)
  select *, row_number() over (partition by symbol_id order by date) rn, max(date) over (partition by symbol_id) lastd from b;
  create index on _b(symbol_id, rn);
  create temp table _e on commit drop as
  select symbol_id, date d, rn, c c0, lastd from _b
  where extract(year from date)=y and abs(hashtext(symbol_id::text||date::text)) % 100 = 0 and rawc>=5 and date < '2026-09-01';
  -- son 20 gün içinde veri bitiyor ve yıl sonu değilse borsadan çıkma sayılır; yıl sonu kesintisi için sonraki yıl verisi zaten var (mart''a kadar)
  insert into t62_res
  with s as (select * from (values ('yok',null::float),('-%5',0.05),('-%10',0.10),('-%15',0.15),('-%20',0.20)) v(stop,p)),
  x as (select e.*, s.stop, e.c0*(1-s.p) sp, (select max(b.rn) from _b b where b.symbol_id=e.symbol_id and b.rn between e.rn+1 and e.rn+20) lrn from _e e cross join s),
  f as (select x.*, (select min(b.rn) from _b b where b.symbol_id=x.symbol_id and b.rn between x.rn+1 and x.rn+20 and x.sp is not null and b.l <= x.sp) hrn from x where x.lrn is not null)
  select f.symbol_id, f.d, f.stop,
    case when f.hrn is null then ln((select b.c from _b b where b.symbol_id=f.symbol_id and b.rn=f.lrn)/f.c0)
         else ln(least((select b.o from _b b where b.symbol_id=f.symbol_id and b.rn=f.hrn), f.sp)/f.c0) end,
    f.hrn - f.rn, (f.lrn - f.rn) < 20
  from f;
  get diagnostics nrow=row_count; return nrow;
end $$;


--
-- Name: t63_step(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.t63_step() RETURNS integer
    LANGUAGE plpgsql
    AS $$ declare yy int; begin
 select y into yy from t63_todo order by y limit 1 for update skip locked; if yy is null then return 0; end if;
 perform t63_year(yy); delete from t63_todo where y=yy; return 1; end $$;


--
-- Name: t63_year(integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.t63_year(y integer) RETURNS integer
    LANGUAGE plpgsql
    AS $$
declare nrow int;
begin
  create temp table _sel on commit drop as
  select q.symbol_id, (date_trunc('month', q.ym) + interval '1 month')::date tym, q.qq from
   (select symbol_id, ym, ntile(5) over (partition by ym order by mom) qq from t56_m where mom is not null and px>=5) q
  where q.qq in (1,5) and extract(year from (q.ym + interval '1 month'))=y;
  create temp table _b on commit drop as
  select d.symbol_id, d.date, date_trunc('month',d.date)::date ym, d.open*d.adj_close/d.close o, d.low*d.adj_close/d.close l, d.high*d.adj_close/d.close h, d.adj_close c
  from daily_bars d join (select distinct symbol_id from _sel) s using(symbol_id)
  where d.date between make_date(y,1,1) and make_date(y,12,31) and d.date>='2006-10-01' and d.date<'2026-10-01' and d.close>0 and d.adj_close>0 and d.open>0 and d.low>0 and d.high>0;
  create temp table _m on commit drop as
  select b.symbol_id, b.ym, (array_agg(o order by date))[1] o0, (array_agg(c order by date desc))[1] c1
  from _b b join _sel s on s.symbol_id=b.symbol_id and s.tym=b.ym group by 1,2;
  insert into t63_res
  with s as (select * from (values ('yok',null::float),('%5',0.05),('%10',0.10),('%15',0.15)) v(stop,p)),
  hl as (select distinct on (b.symbol_id, b.ym, s.stop) b.symbol_id, b.ym, s.stop, least(b.o, m.o0*(1-s.p)) ex
        from _b b join _m m using(symbol_id, ym) cross join s where s.p is not null and b.l <= m.o0*(1-s.p) order by b.symbol_id, b.ym, s.stop, b.date),
  hs as (select distinct on (b.symbol_id, b.ym, s.stop) b.symbol_id, b.ym, s.stop, greatest(b.o, m.o0*(1+s.p)) ex
        from _b b join _m m using(symbol_id, ym) cross join s where s.p is not null and b.h >= m.o0*(1+s.p) order by b.symbol_id, b.ym, s.stop, b.date)
  select m.symbol_id, m.ym, s.stop, coalesce(hl.ex, m.c1)/m.o0 - 1, 1 - coalesce(hs.ex, m.c1)/m.o0
  from _m m cross join s left join hl on hl.symbol_id=m.symbol_id and hl.ym=m.ym and hl.stop=s.stop
  left join hs on hs.symbol_id=m.symbol_id and hs.ym=m.ym and hs.stop=s.stop;
  get diagnostics nrow=row_count; return nrow;
end $$;


--
-- Name: t65_year(integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.t65_year(y integer) RETURNS void
    LANGUAGE plpgsql
    AS $$
begin
create temp table if not exists _b(symbol_id int, date date, close numeric, volume numeric, rn int) on commit drop;
truncate _b;
create temp table if not exists _ev on commit drop as select * from q_ev limit 0;
truncate _ev;
insert into _ev select q.* from q_ev q join us_universe u on u.symbol_id=q.symbol_id and u.dahil and u.sinif like 'ABD şirketi%'
  join us_liq_year l on l.symbol_id=q.symbol_id and l.yr=y and l.traded>=0.5*l.days and l.med_nom>=1e6
  where q.d >= make_date(y,1,1) and q.d < make_date(y+1,1,1) and q.d <= '2026-07-31';
insert into _b select b.symbol_id, b.date, b.close, b.volume, row_number() over (partition by b.symbol_id order by b.date)
  from daily_bars b where b.symbol_id in (select symbol_id from _ev) and b.date between make_date(y,1,1)-10 and make_date(y+1,1,1)+100;
create index on _b(symbol_id, rn); create index on _b(symbol_id, date); analyze _b;
insert into t65_res
with g as (select date, close from daily_bars where symbol_id=50659 and date between make_date(y,1,1)-10 and make_date(y+1,1,1)+100),
lastb as (select symbol_id, max(rn) mrn, max(date) md from _b group by 1),
e3 as (select ev.symbol_id, ev.d, ev.t, ev.est, ev.act,
  case when ev.t='seans öncesi' then f0.rn when ev.t='kapanış sonrası' then f1.rn
   else case when coalesce(f0.volume,0)>=coalesce(f1.volume,0) then f0.rn else f1.rn end end rrn
  from _ev ev
  left join lateral (select rn, volume from _b where _b.symbol_id=ev.symbol_id and _b.date>=ev.d order by date limit 1) f0 on true
  left join lateral (select rn, volume from _b where _b.symbol_id=ev.symbol_id and _b.date>ev.d order by date limit 1) f1 on true),
e4 as (select e3.*, r.date rd, r.close c1, p.close c0, lb.mrn - e3.rrn left_n, lb.md,
  x5.close c5, x5.date d5, x20.close c20, x20.date d20, x60.close c60, x60.date d60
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
 est, act, c0
from e4 where c0>=5 and c1>0;
drop table _b; drop table _ev;
end $$;


--
-- Name: t70_year(integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.t70_year(y integer) RETURNS void
    LANGUAGE plpgsql
    AS $$
begin
create temp table _s on commit drop as
 select distinct n.symbol_id, n.cik from n_sym n join us_universe u on u.symbol_id=n.symbol_id and u.dahil and u.sinif like 'ABD şirketi%'
 join us_liq_year l on l.symbol_id=n.symbol_id and l.yr=y and l.traded>=0.5*l.days and l.med_nom>=1e6
 where exists (select 1 from sec_8k k where k.cik=n.cik and k.accept_ts>=make_date(y,1,1) and k.accept_ts<make_date(y+1,1,1));
create temp table _b on commit drop as
 select b.symbol_id, b.date, b.close, b.volume, row_number() over w rn, lag(b.close) over w pc, lag(b.date) over w pd,
  avg(b.volume) over (partition by b.symbol_id order by b.date rows between 20 preceding and 1 preceding) av
 from daily_bars b where b.symbol_id in (select symbol_id from _s) and b.date between make_date(y,1,1)-45 and make_date(y+1,1,1)+100
 window w as (partition by b.symbol_id order by b.date);
create index on _b(symbol_id,rn); analyze _b;
create temp table _g on commit drop as select date, close, close/lag(close) over (order by date)-1 gr from daily_bars where symbol_id=50659 and date between make_date(y,1,1)-45 and make_date(y+1,1,1)+100;
create index on _g(date);
insert into t70_res
with m as (select b.*, b.close/b.pc-1-g.gr r, b.volume/nullif(b.av,0) vr from _b b join _g g on g.date=b.date
  where b.date>=make_date(y,1,1) and b.date<make_date(y+1,1,1) and b.date<='2026-07-31' and b.pc>=5 and abs(b.close/b.pc-1-g.gr)>=0.08 and b.volume>=2*b.av
  and not exists (select 1 from q_ev e where e.symbol_id=b.symbol_id and e.d between b.date-1 and b.date+3)),
lb as (select symbol_id, max(rn) mrn, max(date) md from _b group by 1)
select m.symbol_id, m.date, m.r, m.vr, kk.items is not null, kk.items,
 case when lb.mrn-m.rn>=5 or lb.md<'2026-10-01' then x5.close/m.close - (select close from _g where date<=x5.date order by date desc limit 1)/(select close from _g where date=m.date) end,
 case when lb.mrn-m.rn>=20 or lb.md<'2026-10-01' then x20.close/m.close - (select close from _g where date<=x20.date order by date desc limit 1)/(select close from _g where date=m.date) end,
 case when lb.mrn-m.rn>=60 or lb.md<'2026-10-01' then x60.close/m.close - (select close from _g where date<=x60.date order by date desc limit 1)/(select close from _g where date=m.date) end
from m join lb on lb.symbol_id=m.symbol_id join _s s on s.symbol_id=m.symbol_id
join _b x5 on x5.symbol_id=m.symbol_id and x5.rn=least(m.rn+5,lb.mrn)
join _b x20 on x20.symbol_id=m.symbol_id and x20.rn=least(m.rn+20,lb.mrn)
join _b x60 on x60.symbol_id=m.symbol_id and x60.rn=least(m.rn+60,lb.mrn)
left join lateral (select string_agg(k.items,';') items from sec_8k k where k.cik=s.cik
  and (k.accept_ts at time zone 'America/New_York') > (m.pd + time '16:00') and (k.accept_ts at time zone 'America/New_York') <= (m.date + time '16:00')
  and k.items <> '2.02' and k.items <> '2.02,9.01' and k.items <> '9.01,2.02') kk on true;
drop table _s; drop table _b; drop table _g;
end $$;


--
-- Name: t71_cls_step(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.t71_cls_step() RETURNS void
    LANGUAGE plpgsql
    AS $$
begin
 if not exists (select 1 from t71_cls_queue) then perform cron.unschedule('t71cls'); return; end if;
 perform net.http_post(url:='https://tradelabb.lovable.app/api/public/classify-moves', body:='{"limit":200}'::jsonb,
  headers:=jsonb_build_object('Content-Type','application/json','Authorization','Bearer '||(select trim(both '"' from value::text) from runner_settings where key='runner_token')), timeout_milliseconds:=300000);
end $$;


--
-- Name: t71_noise(text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.t71_noise(t text) RETURNS boolean
    LANGUAGE sql IMMUTABLE
    AS $$
 select t ~* '(investigat|class action|shareholder alert|investor alert|securities fraud|rosen law|pomerantz|robbins|levi & korsinsky|bragar|faruqi|kessler topaz|glancy|bernstein liebhard|schall law|gross law|deadline|lead plaintiff|stocks? to (buy|watch|sell)|top \d+|\d+ (top |best |great |cheap |growth |dividend )?stocks|best stocks|buy zone|stock market (today|news)|transcript|assets under management|preliminary aum|month-end aum|mid-day|midday|movers|stocks moving|market update|earnings preview|earnings call (on|scheduled)|to (participate|present) (at|in)|conference call to discuss|price target|options|unusual|short interest)'
$$;


--
-- Name: t71_step(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.t71_step() RETURNS void
    LANGUAGE plpgsql
    AS $$
declare r record; j jsonb; k text;
begin
 select trim(both '"' from value::text) into k from runner_settings where key='stocknews_api_key';
 -- parse finished
 for r in select q.*, x.content, x.status_code from t71_req q join net._http_response x on x.id=q.rid where not q.done loop
   if r.status_code=200 and left(r.content,1)='{' then
     j := r.content::jsonb;
     insert into t71_news select r.dt, array(select jsonb_array_elements_text(e->'tickers')), (e->>'date')::timestamptz, e->>'title', e->>'source_name', e->>'news_url'
       from jsonb_array_elements(coalesce(j->'data','[]'::jsonb)) e;
     update t71_req set done=true, total=(j->>'total_pages')::int where id=r.id;
     if coalesce((j->>'total_pages')::int,1) > r.page and r.page < 10 then
       insert into t71_req(dt,pd,chunk,page,tickers) values (r.dt,r.pd,r.chunk,r.page+1,r.tickers);
     end if;
   else
     if r.status_code in (429,500,502,503,504) then update t71_req set rid=null, sent_at=null where id=r.id; else update t71_req set done=true, total=-r.status_code where id=r.id; end if;
   end if;
 end loop;
 -- send one
 select * into r from t71_req where rid is null and not done order by id limit 1;
 if found then
   update t71_req set rid = net.http_get('https://stocknewsapi.com/api/v1?tickers='||r.tickers||'&items=100&page='||r.page||'&date='||to_char(r.pd,'MMDDYYYY')||'-'||to_char(r.dt,'MMDDYYYY')||'&token='||k), sent_at=now() where id=r.id;
   update runner_settings set value=(value::int+1)::text where key='snapi_calls_tradelab';
 else
   perform cron.unschedule('t71');
 end if;
end $$;


--
-- Name: t72_year(integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.t72_year(y integer) RETURNS integer
    LANGUAGE plpgsql
    AS $$
declare nrow int;
begin
  drop table if exists _b; drop table if exists _e; drop table if exists _m;
  create temp table _b on commit drop as
  with sy as (select l.symbol_id from us_liq_year l join us_universe u on u.symbol_id=l.symbol_id and u.dahil
              where l.yr=y-1 and l.traded>=0.5*l.days and l.med_nom>=100000
              and l.symbol_id not in (select drop_id from us_dup_pairs where keep and drop_id is not null)),
  b as (select d.symbol_id, d.date, d.open*d.adj_close/d.close o, d.high*d.adj_close/d.close h, d.low*d.adj_close/d.close l, d.adj_close c, d.close rawc,
          (d.open/d.close < 0.33 or d.open/d.close > 3) bad
        from daily_bars d join sy using(symbol_id)
        where d.date between make_date(y-1,10,1) and make_date(y+1,3,1) and d.close>0 and d.adj_close>0 and d.low>0 and d.open>0),
  b2 as (select *, row_number() over w rn, max(date) over (partition by symbol_id) lastd,
          greatest(h-l, abs(h-lag(c) over w), abs(l-lag(c) over w))/c trp from b window w as (partition by symbol_id order by date))
  select *, avg(trp) over (partition by symbol_id order by date rows 13 preceding) atrp from b2;
  create index on _b(symbol_id, rn);
  create temp table _e on commit drop as
  select e.symbol_id, e.date d, e.rn, e.c c0, e.atrp, e.lastd,
    (select max(b.rn) from _b b where b.symbol_id=e.symbol_id and b.rn between e.rn+1 and e.rn+20) lrn
  from _b e where extract(year from e.date)=y and abs(hashtext(e.symbol_id::text||e.date::text)) % 100 = 0 and e.rawc>=5 and e.date < '2026-08-01' and e.rn>14;
  delete from _e where lrn is null or ((lrn-rn)<20 and lastd >= '2026-10-01')
    or exists (select 1 from _b b where b.symbol_id=_e.symbol_id and b.rn between _e.rn and _e.lrn and b.bad);
  insert into t72_res
  with s as (select * from (values ('yok',null::float,null::float),('-%3',0.03,null),('-%5',0.05,null),('-%8',0.08,null),('-%10',0.10,null),('-%15',0.15,null),
       ('1 ATR',null,1.0),('2 ATR',null,2.0),('3 ATR',null,3.0),('4 ATR',null,4.0),('5 ATR',null,5.0),('6 ATR',null,6.0),('8 ATR',null,8.0)) v(stop,p,k)),
  x as (select e.*, s.stop, case when s.p is not null then e.c0*(1-s.p) when s.k is not null then e.c0*(1-s.k*e.atrp) end sp from _e e cross join s),
  f as (select x.*, (select min(b.rn) from _b b where b.symbol_id=x.symbol_id and b.rn between x.rn+1 and x.lrn and x.sp is not null and b.l <= x.sp) hrn from x)
  select f.symbol_id, f.d, f.stop,
    case when f.hrn is null then ln((select b.c from _b b where b.symbol_id=f.symbol_id and b.rn=f.lrn)/f.c0)
         else ln(least((select b.o from _b b where b.symbol_id=f.symbol_id and b.rn=f.hrn), f.sp)/f.c0) end,
    f.hrn - f.rn, (f.lrn-f.rn)<20
  from f;
  get diagnostics nrow=row_count; return nrow;
end $$;


--
-- Name: t73_year(integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.t73_year(y integer) RETURNS integer
    LANGUAGE plpgsql
    AS $$
declare nrow int;
begin
  drop table if exists _b; drop table if exists _e; drop table if exists _m;
  create temp table _b on commit drop as
  select d.symbol_id, d.date, date_trunc('month',d.date)::date ym, d.open*d.adj_close/d.close o, d.low*d.adj_close/d.close l, d.adj_close c, d.open rawo,
    (d.open/d.close < 0.33 or d.open/d.close > 3) bad
  from daily_bars d join us_liq_year q on q.symbol_id=d.symbol_id and q.yr=y-1 and q.traded>=0.5*q.days and q.med_nom>=100000
  join us_universe u on u.symbol_id=d.symbol_id and u.dahil
  where d.symbol_id not in (select drop_id from us_dup_pairs where keep and drop_id is not null)
    and d.date between make_date(y,1,1) and make_date(y,12,31) and d.date>='2006-10-01' and d.date<'2026-09-01' and d.close>0 and d.adj_close>0 and d.open>0 and d.low>0;
  create temp table _m on commit drop as
  select symbol_id, ym, (array_agg(o order by date))[1] o0, (array_agg(rawo order by date))[1] rawo0, (array_agg(c order by date desc))[1] c1, max(date) d1, bool_or(bad) bad from _b group by 1,2;
  delete from _m where rawo0 < 5 or bad;
  insert into t73_res
  with s as (select * from (values ('yok',null::float),('%1',0.01),('%3',0.03),('%5',0.05),('%10',0.10)) v(stop,p)),
  h as (select distinct on (b.symbol_id, b.ym, s.stop) b.symbol_id, b.ym, s.stop, least(b.o, m.o0*(1-s.p)) ex
        from _b b join _m m using(symbol_id, ym) cross join s where s.p is not null and b.l <= m.o0*(1-s.p) order by b.symbol_id, b.ym, s.stop, b.date)
  select m.symbol_id, m.ym, s.stop, coalesce(h.ex, m.c1)/m.o0 - 1, h.ex is not null, m.d1 < (m.ym + interval '1 month' - interval '7 days')
  from _m m cross join s left join h on h.symbol_id=m.symbol_id and h.ym=m.ym and h.stop=s.stop;
  get diagnostics nrow=row_count; return nrow;
end $$;


--
-- Name: t74_year(integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.t74_year(y integer) RETURNS integer
    LANGUAGE plpgsql
    AS $$
declare nrow int;
begin
 drop table if exists _b; drop table if exists _g;
 create temp table _b on commit drop as
 select b.symbol_id, b.date, b.adj_close c, b.close rawc, b.volume, row_number() over w rn, lag(b.adj_close) over w pc, lag(b.close) over w prawc,
   avg(b.volume) over (partition by b.symbol_id order by b.date rows between 20 preceding and 1 preceding) av, max(b.date) over (partition by b.symbol_id) lastd
 from daily_bars b join us_liq_year l on l.symbol_id=b.symbol_id and l.yr=y-1 and l.traded>=0.5*l.days and l.med_nom>=1e6
 join us_universe u on u.symbol_id=b.symbol_id and u.dahil and u.sinif like 'ABD şirketi%'
 where b.date between make_date(y,1,1)-45 and make_date(y+1,1,1)+45 and b.close>0 and b.adj_close>0
 window w as (partition by b.symbol_id order by b.date);
 create index on _b(symbol_id,rn); analyze _b;
 create temp table _g on commit drop as select date, close, close/lag(close) over (order by date)-1 gr from daily_bars where symbol_id=50659 and date between make_date(y,1,1)-45 and make_date(y+1,1,1)+45;
 create index on _g(date);
 insert into t74_ev
 with m as (select b.*, b.c/b.pc-1-g.gr r, b.volume/nullif(b.av,0) vr from _b b join _g g on g.date=b.date
   where b.date>=make_date(y,1,1) and b.date<make_date(y+1,1,1) and b.date<='2026-08-31' and b.prawc>=5 and b.c/b.pc-1-g.gr>=0.10 and b.volume>=2*b.av
   and not exists (select 1 from q_ev e where e.symbol_id=b.symbol_id and e.d between b.date-1 and b.date+3)
   and not exists (select 1 from q_k202 k where k.symbol_id=b.symbol_id and k.et >= b.date-4 and k.et < b.date + time '16:00')),
 lb as (select symbol_id, max(rn) mrn from _b group by 1)
 select m.symbol_id, m.date, m.rn, m.r, m.vr,
  x1.c/m.c - (select close from _g where date<=x1.date order by date desc limit 1)/(select close from _g where date=m.date),
  x5.c/m.c - (select close from _g where date<=x5.date order by date desc limit 1)/(select close from _g where date=m.date),
  x20.c/m.c - (select close from _g where date<=x20.date order by date desc limit 1)/(select close from _g where date=m.date),
  (lb.mrn-m.rn)<20 and m.lastd < '2026-10-01'
 from m join lb on lb.symbol_id=m.symbol_id
 join _b x1 on x1.symbol_id=m.symbol_id and x1.rn=least(m.rn+1,lb.mrn)
 join _b x5 on x5.symbol_id=m.symbol_id and x5.rn=least(m.rn+5,lb.mrn)
 join _b x20 on x20.symbol_id=m.symbol_id and x20.rn=least(m.rn+20,lb.mrn)
 where lb.mrn>m.rn and ((lb.mrn-m.rn)>=20 or m.lastd < '2026-10-01');
 get diagnostics nrow=row_count; return nrow;
end $$;


--
-- Name: t76_year(integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.t76_year(y integer) RETURNS integer
    LANGUAGE plpgsql
    AS $$
declare nrow int;
begin
  drop table if exists _b; drop table if exists _e;
  create temp table _b on commit drop as
  with sy as (select distinct symbol_id from uni_sp500 where start_date < make_date(y+1,1,1) and (end_date is null or end_date > make_date(y,1,1))),
  b as (select d.symbol_id, d.date, d.open*d.adj_close/d.close o, d.high*d.adj_close/d.close h, d.low*d.adj_close/d.close l, d.adj_close c, d.close rawc,
          (d.open/d.close < 0.33 or d.open/d.close > 3) bad
        from daily_bars d join sy using(symbol_id)
        where d.date between make_date(y-1,10,1) and make_date(y+1,3,1) and d.close>0 and d.adj_close>0 and d.low>0 and d.open>0),
  b2 as (select *, row_number() over w rn, max(date) over (partition by symbol_id) lastd,
          greatest(h-l, abs(h-lag(c) over w), abs(l-lag(c) over w))/c trp from b window w as (partition by symbol_id order by date))
  select *, avg(trp) over (partition by symbol_id order by date rows 13 preceding) atrp from b2;
  create index on _b(symbol_id, rn);
  create temp table _e on commit drop as
  select e.symbol_id, e.date d, e.rn, e.c c0, e.atrp, e.lastd,
    (select max(b.rn) from _b b where b.symbol_id=e.symbol_id and b.rn between e.rn+1 and e.rn+20) lrn
  from _b e where extract(year from e.date)=y and abs(hashtext(e.symbol_id::text||e.date::text)) % 100 = 0 and e.date < '2026-08-01' and e.rn>14
    and exists (select 1 from uni_sp500 s where s.symbol_id=e.symbol_id and s.start_date<=e.date and (s.end_date is null or s.end_date>e.date));
  delete from _e where lrn is null or ((lrn-rn)<20 and lastd >= '2026-10-01')
    or exists (select 1 from _b b where b.symbol_id=_e.symbol_id and b.rn between _e.rn and _e.lrn and b.bad);
  insert into t76_res
  with s as (select * from (values ('yok',null::float,null::float),('-%3',0.03,null),('-%5',0.05,null),('-%8',0.08,null),('-%10',0.10,null),('-%15',0.15,null),('-%20',0.20,null),
       ('1 ATR',null,1.0),('2 ATR',null,2.0),('3 ATR',null,3.0),('4 ATR',null,4.0),('5 ATR',null,5.0),('6 ATR',null,6.0),('8 ATR',null,8.0)) v(stop,p,k)),
  x as (select e.*, s.stop, case when s.p is not null then e.c0*(1-s.p) when s.k is not null then e.c0*(1-s.k*e.atrp) end sp from _e e cross join s),
  f as (select x.*, (select min(b.rn) from _b b where b.symbol_id=x.symbol_id and b.rn between x.rn+1 and x.lrn and x.sp is not null and b.l <= x.sp) hrn from x)
  select f.symbol_id, f.d, f.stop,
    case when f.hrn is null then ln((select b.c from _b b where b.symbol_id=f.symbol_id and b.rn=f.lrn)/f.c0)
         else ln(least((select b.o from _b b where b.symbol_id=f.symbol_id and b.rn=f.hrn), f.sp)/f.c0) end,
    f.hrn - f.rn, (f.lrn-f.rn)<20
  from f;
  get diagnostics nrow=row_count; return nrow;
end $$;


--
-- Name: t77_year(integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.t77_year(y integer) RETURNS integer
    LANGUAGE plpgsql
    AS $$
declare nrow int;
begin
  drop table if exists _b; drop table if exists _m;
  create temp table _b on commit drop as
  select d.symbol_id, d.date, date_trunc('month',d.date)::date ym, d.open*d.adj_close/d.close o, d.low*d.adj_close/d.close l, d.adj_close c,
    (d.open/d.close < 0.33 or d.open/d.close > 3) bad
  from daily_bars d join (select distinct symbol_id from uni_sp500 where start_date < make_date(y+1,1,1) and (end_date is null or end_date > make_date(y,1,1))) s using(symbol_id)
  where d.date between make_date(y,1,1) and make_date(y,12,31) and d.date<'2026-09-01' and d.close>0 and d.adj_close>0 and d.open>0 and d.low>0;
  create temp table _m on commit drop as
  select symbol_id, ym, (array_agg(o order by date))[1] o0, (array_agg(c order by date desc))[1] c1, min(date) d0, bool_or(bad) bad from _b group by 1,2;
  delete from _m where bad or not exists (select 1 from uni_sp500 s where s.symbol_id=_m.symbol_id and s.start_date<=_m.d0 and (s.end_date is null or s.end_date>_m.d0));
  insert into t77_res
  with s as (select * from (values ('yok',null::float),('%1',0.01),('%3',0.03),('%5',0.05),('%10',0.10)) v(stop,p)),
  h as (select distinct on (b.symbol_id, b.ym, s.stop) b.symbol_id, b.ym, s.stop, least(b.o, m.o0*(1-s.p)) ex
        from _b b join _m m using(symbol_id, ym) cross join s where s.p is not null and b.l <= m.o0*(1-s.p) order by b.symbol_id, b.ym, s.stop, b.date)
  select m.symbol_id, m.ym, s.stop, coalesce(h.ex, m.c1)/m.o0 - 1, h.ex is not null
  from _m m cross join s left join h on h.symbol_id=m.symbol_id and h.ym=m.ym and h.stop=s.stop;
  get diagnostics nrow=row_count; return nrow;
end $$;


--
-- Name: t78_build(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.t78_build() RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
-- Test 78: Faz I tabanı kırılımı sonrası 21/63/126 gün getiri, S&P eşit ağırlık tabanına göre
declare spy bigint;
begin
  select id into spy from symbols where code='SPY' limit 1;
  drop table if exists t78_cal; create table t78_cal as select date d, row_number() over (order by date) k from daily_bars where symbol_id=spy;
  create index on t78_cal(d); create index on t78_cal(k);
  drop table if exists t78;
  create table t78 as
  with e as (
    select b.symbol_id, b.end_d wk, b.dir, (select min(c.d) from t78_cal c where c.d >= b.end_d + 7) entry_d
    from base_ev b where b.dir is not null)
  select e.*, c.k from e join t78_cal c on c.d = e.entry_d
  where exists (select 1 from sp500_periods p where p.symbol_id=e.symbol_id and e.entry_d between p.date_from and coalesce(p.date_to, '2100-01-01'));
  alter table t78 add column r21 float8, add column r63 float8, add column r126 float8, add column b21 float8, add column b63 float8, add column b126 float8;
  -- olay getirisi: giriş açılışı (düzeltilmiş) -> h gün sonraki kapanış (yoksa öncesindeki son kapanış)
  update t78 t set
    r21 = (select x.adj_close from daily_bars x where x.symbol_id=t.symbol_id and x.date <= (select d from t78_cal where k=t.k+20) order by x.date desc limit 1) / o.ao - 1,
    r63 = (select x.adj_close from daily_bars x where x.symbol_id=t.symbol_id and x.date <= (select d from t78_cal where k=t.k+62) order by x.date desc limit 1) / o.ao - 1,
    r126 = (select x.adj_close from daily_bars x where x.symbol_id=t.symbol_id and x.date <= (select d from t78_cal where k=t.k+125) order by x.date desc limit 1) / o.ao - 1
  from (select y.symbol_id, y.date, y.open * y.adj_close / nullif(y.close,0) ao from daily_bars y) o
  where o.symbol_id=t.symbol_id and o.date=t.entry_d;
  -- taban: aynı giriş günü tüm S&P üyeleri
  drop table if exists t78_base;
  create table t78_base as
  with dd as (select distinct entry_d, k from t78),
  m as (select dd.entry_d, dd.k, p.symbol_id, y.open * y.adj_close / nullif(y.close,0) ao from dd join sp500_periods p on dd.entry_d between p.date_from and coalesce(p.date_to,'2100-01-01') join daily_bars y on y.symbol_id=p.symbol_id and y.date=dd.entry_d)
  select m.entry_d,
    avg((select x.adj_close from daily_bars x where x.symbol_id=m.symbol_id and x.date <= (select d from t78_cal where k=m.k+20) order by x.date desc limit 1)/m.ao - 1) b21,
    avg((select x.adj_close from daily_bars x where x.symbol_id=m.symbol_id and x.date <= (select d from t78_cal where k=m.k+62) order by x.date desc limit 1)/m.ao - 1) b63,
    avg((select x.adj_close from daily_bars x where x.symbol_id=m.symbol_id and x.date <= (select d from t78_cal where k=m.k+125) order by x.date desc limit 1)/m.ao - 1) b126,
    count(*) nb
  from m group by m.entry_d;
  update t78 t set b21=b.b21, b63=b.b63, b126=b.b126 from t78_base b where b.entry_d=t.entry_d;
  -- ufku veri sonunu aşanlar boş
  update t78 set r21=null, b21=null where k+20 > (select max(k) from t78_cal);
  update t78 set r63=null, b63=null where k+62 > (select max(k) from t78_cal);
  update t78 set r126=null, b126=null where k+125 > (select max(k) from t78_cal);
  insert into runner_settings(key,value) values ('t78_done', now()::text) on conflict (key) do update set value=excluded.value;
end $$;


--
-- Name: t78_mc(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.t78_mc() RETURNS void
    LANGUAGE plpgsql
    AS $$
begin
 drop table if exists t78_pool;
 create table t78_pool as
 select case when d<'2018-01-01' then 'ana' else 'kontrol' end per,
   row_number() over (partition by case when d<'2018-01-01' then 'ana' else 'kontrol' end order by symbol_id, d) rn,
   max(ret) filter (where stop='yok') r0, max(ret) filter (where stop='-%5') r5, max(ret) filter (where stop='-%10') r10,
   max(ret) filter (where stop='-%15') r15, max(ret) filter (where stop='-%20') r20
 from t76_res group by symbol_id, d;
 create index on t78_pool(per, rn);
 perform setseed(0.42);
 drop table if exists t78_paths;
 create table t78_paths as
 with dr as (select p.per, g.path, k.k, 1 + floor(random() * p.n)::int pick
   from (select per, count(*) n from t78_pool group by per) p cross join generate_series(1,10000) g(path) cross join generate_series(1,126) k(k)),
 j as (select d.per, d.path, d.k, p.r0, p.r5, p.r10, p.r15, p.r20 from dr d join t78_pool p on p.per=d.per and p.rn=d.pick),
 c as (select per, path, k, sum(r0) over w c0, sum(r5) over w c5, sum(r10) over w c10, sum(r15) over w c15, sum(r20) over w c20
   from j window w as (partition by per, path order by k)),
 m as (select *, c0 - greatest(0, max(c0) over w) d0, c5 - greatest(0, max(c5) over w) d5, c10 - greatest(0, max(c10) over w) d10,
   c15 - greatest(0, max(c15) over w) d15, c20 - greatest(0, max(c20) over w) d20 from c window w as (partition by per, path order by k))
 select per, path,
  max(c0) filter (where k=126) f0, max(c5) filter (where k=126) f5, max(c10) filter (where k=126) f10, max(c15) filter (where k=126) f15, max(c20) filter (where k=126) f20,
  min(d0) dd0, min(d5) dd5, min(d10) dd10, min(d15) dd15, min(d20) dd20
 from m group by per, path;
end $$;


--
-- Name: t79_year(integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.t79_year(y integer) RETURNS integer
    LANGUAGE plpgsql
    AS $$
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
end $$;


--
-- Name: t82_83_build(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.t82_83_build() RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
-- Test 82 (12−1 momentum, aylık) ve 83 (haftalık kaybedenler) — S&P 500 point-in-time
begin
  drop table if exists tb_px;
  create table tb_px as
  with s as (select distinct symbol_id from sp500_periods where symbol_id is not null),
  b as (select d.symbol_id, d.date, d.adj_close from daily_bars d join s using(symbol_id) where d.date >= '2002-06-01' and d.adj_close > 0)
  select 'm'::text k, symbol_id, date_trunc('month', date)::date p, (array_agg(adj_close order by date desc))[1] c, max(date) last_d from b group by 1,2,3
  union all
  select 'w', symbol_id, date_trunc('week', date)::date, (array_agg(adj_close order by date desc))[1], max(date) from b group by 1,2,3;
  create index on tb_px(k, symbol_id, p);
  -- dönem sonları: SPY takvimi
  drop table if exists tb_pe;
  create table tb_pe as
  select 'm'::text k, date_trunc('month', date)::date p, max(date) e from daily_bars where symbol_id=(select id from symbols where code='SPY' limit 1) and date>='2002-06-01' group by 2
  union all select 'w', date_trunc('week', date)::date, max(date) from daily_bars where symbol_id=(select id from symbols where code='SPY' limit 1) and date>='2002-06-01' group by 2;
  -- üyeler ve sinyaller
  drop table if exists tb_sig;
  create table tb_sig as
  select e.k, e.p, e.e, m.symbol_id,
    x0.c c0,
    (select c from tb_px y where y.k=e.k and y.symbol_id=m.symbol_id and y.p = (e.p + case when e.k='m' then interval '1 month' else interval '7 day' end)::date) c1,
    case when e.k='m' then (select c from tb_px y where y.k='m' and y.symbol_id=m.symbol_id and y.p=(e.p - interval '1 month')::date) / nullif((select c from tb_px y where y.k='m' and y.symbol_id=m.symbol_id and y.p=(e.p - interval '12 month')::date),0) - 1
         else x0.c / nullif((select c from tb_px y where y.k='w' and y.symbol_id=m.symbol_id and y.p=(e.p - interval '7 day')::date),0) - 1 end sig
  from tb_pe e
  join sp500_periods m on m.symbol_id is not null and e.e between m.date_from and coalesce(m.date_to,'2100-01-01')
  join tb_px x0 on x0.k=e.k and x0.symbol_id=m.symbol_id and x0.p=e.p and x0.last_d = e.e;
  insert into runner_settings(key,value) values ('t8283_done', now()::text) on conflict (key) do update set value=excluded.value;
end $$;


--
-- Name: t82_year(integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.t82_year(y integer) RETURNS integer
    LANGUAGE plpgsql
    AS $$
declare nrow int;
begin
 drop table if exists _b; drop table if exists _g;
 create temp table _b on commit drop as
 select b.symbol_id, b.date, b.adj_close c, b.close rawc, b.volume, row_number() over w rn, lag(b.adj_close) over w pc, lag(b.close) over w prawc,
   avg(b.volume) over (partition by b.symbol_id order by b.date rows between 20 preceding and 1 preceding) av, max(b.date) over (partition by b.symbol_id) lastd
 from daily_bars b join (select distinct symbol_id from uni_sp500 where start_date < make_date(y+1,1,1) and (end_date is null or end_date > make_date(y,1,1))) s using(symbol_id)
 where b.date between make_date(y,1,1)-45 and make_date(y+1,1,1)+45 and b.close>0 and b.adj_close>0
 window w as (partition by b.symbol_id order by b.date);
 create index on _b(symbol_id,rn); analyze _b;
 create temp table _g on commit drop as select date, close, close/lag(close) over (order by date)-1 gr from daily_bars where symbol_id=50659 and date between make_date(y,1,1)-45 and make_date(y+1,1,1)+45;
 create index on _g(date);
 insert into t82_ev
 with m as (select b.*, b.c/b.pc-1-g.gr r, b.volume/nullif(b.av,0) vr from _b b join _g g on g.date=b.date
   where b.date>=make_date(y,1,1) and b.date<make_date(y+1,1,1) and b.date<='2026-08-31' and b.prawc>=5 and b.c/b.pc-1-g.gr>=0.05 and b.volume>=2*b.av
   and exists (select 1 from uni_sp500 s where s.symbol_id=b.symbol_id and s.start_date<=b.date and (s.end_date is null or s.end_date>b.date))
   and not exists (select 1 from q_ev e where e.symbol_id=b.symbol_id and e.d between b.date-1 and b.date+3)
   and not exists (select 1 from q_k202 k where k.symbol_id=b.symbol_id and k.et >= b.date-4 and k.et < b.date + time '16:00')),
 lb as (select symbol_id, max(rn) mrn from _b group by 1)
 select m.symbol_id, m.date, m.rn, m.r, m.vr,
  x1.c/m.c - (select close from _g where date<=x1.date order by date desc limit 1)/(select close from _g where date=m.date),
  x5.c/m.c - (select close from _g where date<=x5.date order by date desc limit 1)/(select close from _g where date=m.date),
  x20.c/m.c - (select close from _g where date<=x20.date order by date desc limit 1)/(select close from _g where date=m.date),
  (lb.mrn-m.rn)<20 and m.lastd < '2026-10-01'
 from m join lb on lb.symbol_id=m.symbol_id
 join _b x1 on x1.symbol_id=m.symbol_id and x1.rn=least(m.rn+1,lb.mrn)
 join _b x5 on x5.symbol_id=m.symbol_id and x5.rn=least(m.rn+5,lb.mrn)
 join _b x20 on x20.symbol_id=m.symbol_id and x20.rn=least(m.rn+20,lb.mrn)
 where lb.mrn>m.rn and ((lb.mrn-m.rn)>=20 or m.lastd < '2026-10-01');
 get diagnostics nrow=row_count; return nrow;
end $$;


--
-- Name: t83_build(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.t83_build() RETURNS integer
    LANGUAGE plpgsql
    SET statement_timeout TO '0'
    AS $$
begin
drop table if exists t83_we; drop table if exists t83_px; drop table if exists t83_pick; drop table if exists t83w;
create table t83_we as select d, lead(d) over (order by d) nd, lag(d) over (order by d) pd from (select max(date) d from daily_bars where symbol_id=50666 and date between '2003-09-01' and '2026-10-31' group by date_trunc('week',date)) z;
create table t83_px as select b.symbol_id, w.d, b.adj_close a from t83_we w join daily_bars b on b.date=w.d where b.symbol_id in (select symbol_id from sp500_periods);
create index on t83_px(symbol_id, d);
create table t83_pick as
with m as (select w.d, w.pd, w.nd, p.symbol_id from t83_we w join sp500_periods p on w.d>=p.date_from and w.d<=coalesce(p.date_to,'9999-12-31') where w.pd is not null and w.nd is not null),
r as (select m.*, x.a a0, y.a ap, z.a an from m join t83_px x on x.symbol_id=m.symbol_id and x.d=m.d join t83_px y on y.symbol_id=m.symbol_id and y.d=m.pd left join t83_px z on z.symbol_id=m.symbol_id and z.d=m.nd),
r2 as (select d, symbol_id, a0/ap-1 rw, coalesce(an, (select q.adj_close from daily_bars q where q.symbol_id=r.symbol_id and q.date<=r.nd order by q.date desc limit 1))/a0-1 fwd from r)
select d, symbol_id, fwd, percent_rank() over (partition by d order by rw) < 0.10 los from r2;
create table t83w as
with s as (select d, avg(fwd) filter (where los) port, avg(fwd) bench, count(*) filter (where los) nl from t83_pick group by d),
lp as (select d, symbol_id from t83_pick where los),
t as (select w.d, (select count(*) from lp a where a.d=w.d and not exists (select 1 from lp b where b.d=w.pd and b.symbol_id=a.symbol_id)) new_n from t83_we w)
select s.d, s.port, s.bench, s.nl, t.new_n, w.nd from s join t on t.d=s.d join t83_we w on w.d=s.d;
return (select count(*) from t83w);
end $$;


--
-- Name: t85_build(numeric); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.t85_build(p_thr numeric) RETURNS integer
    LANGUAGE plpgsql
    AS $$
-- Test 85 motoru. Sinyal: (C/SMA50-1)/(ATR14/C) >= p_thr (ATR Wilder). Giriş +1 açılış, çıkış +21 kapanış; pozisyon açıkken yeni giriş yok.
declare s record; d date[]; o float8[]; h float8[]; l float8[]; c float8[]; n int; i int; j int; k int;
  atr float8; sma float8; tr float8; m float8; busy_until int; mx float8; cnt int := 0;
begin
  perform set_config('statement_timeout','0',true);
  delete from t85_trades where thr=p_thr;
  for s in select distinct symbol_id from sp500_periods loop
    select array_agg(date order by date), array_agg(open*adj_factor order by date), array_agg(high*adj_factor order by date),
           array_agg(low*adj_factor order by date), array_agg(close*adj_factor order by date)
      into d,o,h,l,c from daily_bars where symbol_id=s.symbol_id and close>0 and adj_factor>0;
    n := coalesce(array_length(d,1),0);
    if n < 80 then continue; end if;
    atr := null; busy_until := 0;
    for i in 2..n loop
      tr := greatest(h[i]-l[i], abs(h[i]-c[i-1]), abs(l[i]-c[i-1]));
      if i <= 15 then atr := coalesce(atr,0) + tr/14.0; continue; end if;
      atr := (atr*13 + tr)/14.0;
      if i < 50 or i <= busy_until or i+1 > n then continue; end if;
      select avg(x) into sma from unnest(c[i-49:i]) x;
      if atr <= 0 or sma <= 0 then continue; end if;
      m := (c[i]/sma - 1) / (atr/c[i]);
      if m < p_thr then continue; end if;
      if not exists (select 1 from sp500_periods p where p.symbol_id=s.symbol_id and p.date_from<=d[i] and coalesce(p.date_to,'2100-01-01')>=d[i]) then continue; end if;
      k := least(i+21, n);
      select max(abs(c[t]/c[t-1]-1)) into mx from generate_series(i+1, k) t;
      insert into t85_trades values (p_thr, s.symbol_id, d[i], m, d[i+1], o[i+1],
        d[least(i+5,n)], c[least(i+5,n)], d[least(i+10,n)], c[least(i+10,n)], d[k], c[k], k-i, mx);
      cnt := cnt+1; busy_until := k;
    end loop;
  end loop;
  return cnt;
end $$;


--
-- Name: t88_keep(text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.t88_keep(uu text) RETURNS TABLE(symbol_id integer, d date)
    LANGUAGE plpgsql
    AS $$
declare r record; ls int:=-1; lrn int:=-100;
begin
 for r in select t.symbol_id, t.d, x.td from t88_tr t join t88_td x on x.d=t.d where t.u=uu order by t.symbol_id, t.d loop
  if r.symbol_id<>ls or r.td-lrn>5 then symbol_id:=r.symbol_id; d:=r.d; return next; ls:=r.symbol_id; lrn:=r.td; end if;
 end loop;
end $$;


--
-- Name: t88_year(integer, text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.t88_year(y integer, u text) RETURNS integer
    LANGUAGE plpgsql
    AS $$
declare nrow int;
begin
 drop table if exists _s; drop table if exists _b; drop table if exists _g; drop table if exists _c;
 if u='sp' then
  create temp table _s on commit drop as select distinct symbol_id::int symbol_id from uni_sp500 where start_date < make_date(y+1,1,1) and (end_date is null or end_date > make_date(y,1,1));
 else
  create temp table _s on commit drop as select distinct symbol_id from uni_russell where yr in (y-1,y) and grp in ('R1000','R2000');
 end if;
 create temp table _b on commit drop as
 select b.symbol_id, b.date, b.adj_close c, b.close rawc, b.volume v, row_number() over w rn,
  lag(b.adj_close) over w pc, lag(b.close) over w prawc,
  avg(b.adj_close) over (partition by b.symbol_id order by b.date rows between 199 preceding and current row) ma,
  count(*) over (partition by b.symbol_id order by b.date rows between 199 preceding and current row) nma,
  avg(b.close*b.volume) over (partition by b.symbol_id order by b.date rows between 20 preceding and 1 preceding) nom20,
  max(b.date) over (partition by b.symbol_id) lastd
 from daily_bars b join _s using(symbol_id)
 where b.date between make_date(y-1,1,1) and make_date(y+1,1,20) and b.close>0 and b.adj_close>0
 window w as (partition by b.symbol_id order by b.date);
 create index on _b(symbol_id, rn); analyze _b;
 create temp table _g on commit drop as select date, close from daily_bars where symbol_id=50659 and date between make_date(y-1,12,1) and make_date(y+1,1,20);
 create index on _g(date);
 -- aday günler: üye, 200 GOH üstü, fiyat, hacim
 create temp table _c on commit drop as
 select b.* from _b b
 where b.date>=make_date(y,1,1) and b.date<make_date(y+1,1,1) and b.date<='2026-08-31'
  and b.nma=200 and b.c>b.ma and b.prawc>=5 and b.c/b.pc between 0.33 and 3
  and (u='sp' or b.nom20>=1000000)
  and (case when u='sp' then exists (select 1 from uni_sp500 s where s.symbol_id=b.symbol_id and s.start_date<=b.date and (s.end_date is null or s.end_date>b.date))
       else exists (select 1 from uni_russell r where r.symbol_id=b.symbol_id and r.grp in ('R1000','R2000') and r.yr = case when extract(month from b.date)>=6 then extract(year from b.date)::int else extract(year from b.date)::int-1 end)
        and not exists (select 1 from uni_sp500 s where s.symbol_id=b.symbol_id and s.start_date<=b.date and (s.end_date is null or s.end_date>b.date)) end);
 create index on _c(symbol_id, rn); analyze _c;
 -- çıkış fiyatları
 drop table if exists _x;
 create temp table _x on commit drop as
 with lb as (select symbol_id, max(rn) mrn from _b group by 1)
 select c.symbol_id, c.date d, c.rn, c.c, lb.mrn, c.lastd,
  x1.c c1, x3.c c3, x5.c c5, x1.date d1, x3.date d3, x5.date d5
 from _c c join lb using(symbol_id)
 join _b x1 on x1.symbol_id=c.symbol_id and x1.rn=least(c.rn+1,lb.mrn)
 join _b x3 on x3.symbol_id=c.symbol_id and x3.rn=least(c.rn+3,lb.mrn)
 join _b x5 on x5.symbol_id=c.symbol_id and x5.rn=least(c.rn+5,lb.mrn)
 where lb.mrn>c.rn and ((lb.mrn-c.rn)>=5 or c.lastd < '2026-10-01');
 -- taban (rastgele gün)
 insert into t88_base
 select u, date_trunc('month',x.d)::date, count(*),
  sum(x.c1/x.c - (select close from _g where date<=x.d1 order by date desc limit 1)/g0.close),
  sum(x.c3/x.c - (select close from _g where date<=x.d3 order by date desc limit 1)/g0.close),
  sum(x.c5/x.c - (select close from _g where date<=x.d5 order by date desc limit 1)/g0.close)
 from _x x join _g g0 on g0.date=x.d group by 1,2;
 -- sinyaller: RSI(2)
 insert into t88_tr
 with r as (
  select x.symbol_id, x.d, x.rn,
   sum(greatest(h.c-h.pc,0)*power(0.5, x.rn-h.rn+1)) au, sum(greatest(h.pc-h.c,0)*power(0.5, x.rn-h.rn+1)) ad
  from _x x join _b h on h.symbol_id=x.symbol_id and h.rn between x.rn-9 and x.rn and h.pc is not null
  group by 1,2,3)
 select u, x.symbol_id, x.d, x.rn, 100*r.au/nullif(r.au+r.ad,0),
  x.c1/x.c-1, x.c3/x.c-1, x.c5/x.c-1,
  (select close from _g where date<=x.d1 order by date desc limit 1)/g0.close-1,
  (select close from _g where date<=x.d3 order by date desc limit 1)/g0.close-1,
  (select close from _g where date<=x.d5 order by date desc limit 1)/g0.close-1,
  (x.mrn-x.rn)<5
 from _x x join r using(symbol_id, d, rn) join _g g0 on g0.date=x.d
 where 100*r.au/nullif(r.au+r.ad,0) < 5;
 get diagnostics nrow=row_count; return nrow;
end $$;


--
-- Name: t89_build(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.t89_build() RETURNS integer
    LANGUAGE plpgsql
    AS $$
declare spy bigint := (select id from symbols where code='SPY' and exchange='US');
begin
  perform set_config('statement_timeout','0',true);
  drop table if exists t89;
  create table t89 as
  select e.id, e.symbol_id, e.code, e.date, e.r, e.z, e.ntype, sign(e.r) dir,
    (select close*adj_factor from daily_bars b where b.symbol_id=e.symbol_id and b.date=e.date) c0,
    atr_at(e.symbol_id, (select max(date) from daily_bars b where b.symbol_id=e.symbol_id and b.date<e.date)) atr
  from news_events e where e.ntype is not null;
  alter table t89 add column c5 float8, add column c21 float8, add column c63 float8, add column maxabs float8;
  update t89 t set c5=(select close*adj_factor from daily_bars b where b.symbol_id=t.symbol_id and b.date>t.date order by date offset 4 limit 1),
    c21=(select close*adj_factor from daily_bars b where b.symbol_id=t.symbol_id and b.date>t.date order by date offset 20 limit 1),
    c63=(select close*adj_factor from daily_bars b where b.symbol_id=t.symbol_id and b.date>t.date order by date offset 62 limit 1);
  update t89 t set maxabs=(select max(abs(x.c/x.p-1)) from (select close*adj_factor c, lag(close*adj_factor) over (order by date) p from daily_bars b where b.symbol_id=t.symbol_id and b.date>=t.date order by date limit 64) x);
  comment on table t89 is 'Test 89 (2019 keşif): haberli sert günler, tür, ATR (gün-1), 5/21/63 gün sonraki kapanış.';
  return (select count(*) from t89);
end $$;


--
-- Name: t92_keep(text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.t92_keep(tt text) RETURNS TABLE(symbol_id integer, d date)
    LANGUAGE plpgsql
    AS $$
declare r record; ls int:=-1; lrn int:=-100;
begin
 for r in select t.symbol_id, t.d, x.td from t92_tr t join t88_td x on x.d=t.d where t.typ=tt order by t.symbol_id, t.d loop
  if r.symbol_id<>ls or r.td-lrn>10 then symbol_id:=r.symbol_id; d:=r.d; return next; ls:=r.symbol_id; lrn:=r.td; end if;
 end loop;
end $$;


--
-- Name: t92_year(integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.t92_year(y integer) RETURNS integer
    LANGUAGE plpgsql
    AS $$
declare nrow int; r record; ls int:=-1; atr float8; n int; trsum float8;
begin
 drop table if exists _s; drop table if exists _b; drop table if exists _g; drop table if exists _a; drop table if exists _m;
 create temp table _s on commit drop as select distinct symbol_id::int symbol_id from uni_sp500 where start_date < make_date(y+1,1,1) and (end_date is null or end_date > make_date(y,1,1));
 create temp table _b on commit drop as
 select b.symbol_id, b.date, b.adj_close c, b.close rawc, b.high*b.adj_close/b.close h, b.low*b.adj_close/b.close l, b.volume v,
  row_number() over w rn, lag(b.adj_close) over w pc, lag(b.close) over w prawc, max(b.date) over (partition by b.symbol_id) lastd
 from daily_bars b join _s using(symbol_id)
 where b.date between make_date(y-1,1,1) and make_date(y+1,2,15) and b.close>0 and b.adj_close>0 and b.high>0 and b.low>0
 window w as (partition by b.symbol_id order by b.date);
 create index on _b(symbol_id, rn);
 -- ATR (Wilder 14) sırayla
 create temp table _a (symbol_id int, rn int, atr float8) on commit drop;
 for r in select symbol_id, rn, greatest(h-l, abs(h-coalesce(pc,c)), abs(l-coalesce(pc,c))) tr from _b order by symbol_id, rn loop
  if r.symbol_id<>ls then ls:=r.symbol_id; n:=0; trsum:=0; atr:=null; end if;
  n:=n+1;
  if n<=14 then trsum:=trsum+r.tr; if n=14 then atr:=trsum/14; end if;
  else atr:=(atr*13+r.tr)/14; end if;
  insert into _a values (r.symbol_id, r.rn, atr);
 end loop;
 create index on _a(symbol_id, rn); analyze _b; analyze _a;
 create temp table _g on commit drop as select date, close, row_number() over (order by date) grn from daily_bars where symbol_id=50659 and date between make_date(y-1,1,1) and make_date(y+1,2,15);
 create index on _g(date); create index on _g(grn);
 create temp table _m on commit drop as
 select b.*, a.atr, g.grn,
  stddev(b.c/b.pc-1) over (partition by b.symbol_id order by b.rn rows between 65 preceding and 6 preceding) sig,
  lag(b.c,5) over w c5,
  max(b.v) over (partition by b.symbol_id order by b.rn rows between 4 preceding and current row) vmax5,
  avg(b.v) over (partition by b.symbol_id order by b.rn rows between 25 preceding and 6 preceding) av20,
  avg(b.c) over (partition by b.symbol_id order by b.rn rows between 49 preceding and current row) ma50,
  avg(b.c) over (partition by b.symbol_id order by b.rn rows between 199 preceding and current row) ma200,
  count(*) over (partition by b.symbol_id order by b.rn rows between 199 preceding and current row) n200
 from _b b join _a a using(symbol_id, rn) join _g g on g.date=b.date
 window w as (partition by b.symbol_id order by b.rn);
 drop table if exists _c; drop table if exists _c0;
 create temp table _c0 on commit drop as
 select m.*, lag(m.ma200,5) over w ma200_5, lag(m.n200,5) over w n200_5, lag(m.c,5) over w cl5,
  (m.c/m.c5-1) - (g0.close/g5.close-1) d5, case when m.atr>0 and m.rn>=60 then (m.c/m.ma50-1)/(m.atr/m.c) end mult
 from _m m left join _g g0 on g0.grn=m.grn left join _g g5 on g5.grn=m.grn-5 window w as (partition by m.symbol_id order by m.rn);
 create temp table _c on commit drop as
 select x.*, lag(x.fcap) over w pcap, lag(x.fatr) over w patr from (
  select c0.*, coalesce(c0.sig is not null and c0.c5 is not null and c0.d5 <= -2*c0.sig*sqrt(5) and c0.vmax5 >= 2*c0.av20 and c0.n200_5=200 and c0.cl5 > c0.ma200_5, false) fcap,
   coalesce(c0.mult <= -5, false) fatr from _c0 c0) x window w as (partition by x.symbol_id order by x.rn);
 delete from _c where not (date>=make_date(y,1,1) and date<make_date(y+1,1,1) and date<='2026-08-31' and prawc>=5 and c/pc between 0.33 and 3
   and exists (select 1 from uni_sp500 s where s.symbol_id=_c.symbol_id and s.start_date<=_c.date and (s.end_date is null or s.end_date>_c.date)));
 insert into t92_tr
 with sg as (
  select 'cap' typ, c.symbol_id, c.date d, c.rn, c.d5 val from _c c where c.fcap and not coalesce(c.pcap,false)
  union all
  select 'atr5', c.symbol_id, c.date, c.rn, c.mult from _c c where c.fatr and not coalesce(c.patr,true)),
 lb as (select symbol_id, max(rn) mrn from _b group by 1)
 select s.typ, s.symbol_id, s.d, s.val,
  x1.c/b0.c-1, x3.c/b0.c-1, x5.c/b0.c-1, x10.c/b0.c-1, x20.c/b0.c-1,
  (select close from _g where date<=x1.date order by date desc limit 1)/g0.close-1,
  (select close from _g where date<=x3.date order by date desc limit 1)/g0.close-1,
  (select close from _g where date<=x5.date order by date desc limit 1)/g0.close-1,
  (select close from _g where date<=x10.date order by date desc limit 1)/g0.close-1,
  (select close from _g where date<=x20.date order by date desc limit 1)/g0.close-1,
  (lb.mrn-s.rn)<20
 from sg s join lb using(symbol_id) join _b b0 on b0.symbol_id=s.symbol_id and b0.rn=s.rn join _g g0 on g0.date=s.d
 join _b x1 on x1.symbol_id=s.symbol_id and x1.rn=least(s.rn+1,lb.mrn)
 join _b x3 on x3.symbol_id=s.symbol_id and x3.rn=least(s.rn+3,lb.mrn)
 join _b x5 on x5.symbol_id=s.symbol_id and x5.rn=least(s.rn+5,lb.mrn)
 join _b x10 on x10.symbol_id=s.symbol_id and x10.rn=least(s.rn+10,lb.mrn)
 join _b x20 on x20.symbol_id=s.symbol_id and x20.rn=least(s.rn+20,lb.mrn)
 where lb.mrn>s.rn and ((lb.mrn-s.rn)>=20 or b0.lastd<'2026-10-01');
 get diagnostics nrow=row_count; return nrow;
end $$;


--
-- Name: t9x_build(integer, text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.t9x_build(y integer, tbl text) RETURNS integer
    LANGUAGE plpgsql
    AS $_$
declare r record; ls bigint:=-1; atr float8; n int; trsum float8; nrow int;
begin
 drop table if exists _cl; drop table if exists _b; drop table if exists _a;
 create temp table _cl on commit drop as
  select distinct on (c.symbol_id, c.quarter) c.symbol_id, c.quarter, c.reported, c.report_time, c.surprise_pct,
   exists(select 1 from av19_cand k where k.keep and k.symbol_id=c.symbol_id and k.quarter=c.quarter) ev
  from av19_calls c
  where c.reported>=make_date(y,1,1) and c.reported<make_date(y+1,1,1)
   and exists(select 1 from av19 a where a.symbol_id=c.symbol_id and a.quarter=c.quarter and jsonb_typeof(a.body->'transcript')='array' and jsonb_array_length(a.body->'transcript')>0 and a.bad is null)
  order by c.symbol_id, c.quarter, c.reported;
 create temp table _b on commit drop as
  select b.symbol_id, b.date, b.adj_close c, b.high*b.adj_close/b.close h, b.low*b.adj_close/b.close l,
   row_number() over w rn, lag(b.adj_close) over w pc
  from daily_bars b where b.symbol_id in (select symbol_id from _cl)
   and b.date between make_date(y-1,6,1) and make_date(y+1,8,31) and b.close>0 and b.adj_close>0 and b.high>0 and b.low>0
  window w as (partition by b.symbol_id order by b.date);
 create index on _b(symbol_id, rn); create index on _b(symbol_id, date);
 create temp table _a (symbol_id bigint, rn int, atr float8) on commit drop;
 for r in select symbol_id, rn, greatest(h-l, abs(h-coalesce(pc,c)), abs(l-coalesce(pc,c))) tr from _b order by symbol_id, rn loop
  if r.symbol_id<>ls then ls:=r.symbol_id; n:=0; trsum:=0; atr:=null; end if;
  n:=n+1;
  if n<=14 then trsum:=trsum+r.tr; if n=14 then atr:=trsum/14; end if; else atr:=(atr*13+r.tr)/14; end if;
  insert into _a values (r.symbol_id, r.rn, atr);
 end loop;
 create index on _a(symbol_id, rn);
 execute format('drop table if exists %I', tbl);
 execute format($q$create table %I as
  select cl.symbol_id, cl.quarter, cl.reported, cl.report_time, cl.surprise_pct, cl.ev, b0.date d0, b0.c c0, a.atr,
   (select c from _b where symbol_id=b0.symbol_id and rn=b0.rn+21) c21,
   (select c from _b where symbol_id=b0.symbol_id and rn=b0.rn+63) c63,
   (select c from _b where symbol_id=b0.symbol_id and rn=b0.rn+126) c126,
   (select max(abs(c/pc-1)) from _b where symbol_id=b0.symbol_id and rn between b0.rn+1 and b0.rn+126) maxabs
  from _cl cl
  join lateral (select * from _b where symbol_id=cl.symbol_id and (date>cl.reported or (date=cl.reported and cl.report_time in ('pre-market','BeforeMarket'))) order by date limit 1) b0 on true
  left join _a a on a.symbol_id=b0.symbol_id and a.rn=b0.rn-1
  where exists(select 1 from sp500_periods p where p.symbol_id=cl.symbol_id and p.date_from<=b0.date and (p.date_to is null or p.date_to>=b0.date))$q$, tbl);
 execute format('select count(*) from %I', tbl) into nrow; return nrow;
end $_$;


--
-- Name: tear_all_3140(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.tear_all_3140() RETURNS void
    LANGUAGE plpgsql
    SET statement_timeout TO '0'
    AS $$
declare n text := 'Strateji: sinyal başına sermayenin 1/30''u, en fazla 30 pozisyon, 60 işlem günü; gidiş-dönüş maliyet dahil. Benchmark: ';
begin
 perform tear_make(153,'micro_L_f_60_0.01','IWM','IWM (Russell 2000)', n||'IWM al-tut.');
 perform tear_make(154,'micro_S_f_60_0.01','IWM','IWM (Russell 2000)', n||'IWM al-tut.');
 perform tear_make(155,'small_L_f_60_0.005','IWM','IWM (Russell 2000)', n||'IWM al-tut.');
 perform tear_make(156,'small_S_f_60_0.005','IWM','IWM (Russell 2000)', n||'IWM al-tut.');
 perform tear_make(157,'mid_L_f_60_0.002','IWM','IWM (Russell 2000)', n||'IWM al-tut.');
 perform tear_make(158,'mid_S_f_60_0.002','IWM','IWM (Russell 2000)', n||'IWM al-tut.');
 perform tear_make(159,'micro_L_r2_60_0.01','IWM','IWM (Russell 2000)', n||'IWM al-tut.');
 perform tear_make(160,'micro_L_s1.5_60_0.01','micro_L_s1_60_0.01','Eşit pozisyon (aynı sinyaller)', n||'aynı sinyallerde eşit pozisyon.');
 perform tear_make(161,'micro_L_h2_60_0.01','IWM','IWM (Russell 2000)', n||'IWM al-tut.');
 perform tear_make(162,'micro_L_a2_60_0.01','IWM','IWM (Russell 2000)', n||'IWM al-tut.');
 insert into runner_settings(key,value,updated_at) values('tear_3140_done',now()::text,now()) on conflict (key) do update set value=excluded.value, updated_at=now();
end $$;


--
-- Name: tear_make(bigint, text, text, text, text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.tear_make(p_test bigint, p_k text, p_b text, p_bh text, p_note text) RETURNS void
    LANGUAGE plpgsql
    SET statement_timeout TO '0'
    AS $$
declare s jsonb; tb jsonb;
begin
 with a as (select k, d, eq, inv from orb_eq where k in (p_k, p_b) union all select k, d, eq, inv from t150_all where k = p_b),
 m as (select k, to_char(d,'YYYY-MM') x, (array_agg(eq order by d desc))[1] eq, avg(inv) inv from a group by 1,2),
 n as (select k, x, eq/first_value(eq) over (partition by k order by x) eqn, eq/max(eq) over (partition by k order by x) - 1 dd, inv from m)
 select jsonb_build_object('x', (select jsonb_agg(x order by x) from n where k=p_k),
   'eq', (select jsonb_agg(round(eqn::numeric,4) order by x) from n where k=p_k),
   'dd', (select jsonb_agg(round(dd::numeric,4) order by x) from n where k=p_k),
   'pos', (select jsonb_agg(round(coalesce(inv,0)::numeric,3) order by x) from n where k=p_k),
   'beq', (select jsonb_agg(round(eqn::numeric,4) order by x) from n where k=p_b),
   'bdd', (select jsonb_agg(round(dd::numeric,4) order by x) from n where k=p_b)) into s;
 with a as (select k, d, eq, inv from orb_eq where k in (p_k, p_b) union all select k, d, eq, inv from t150_all where k = p_b),
 r as (select k, d, eq, inv, eq/lag(eq) over (partition by k order by d)-1 r, case when d<'2020-01-01' then 'ana' else 'kontrol' end p from a),
 dd as (select *, eq/max(eq) over (partition by k,p order by d)-1 ddv from r),
 mt as (select p, k, ((exp(sum(ln(greatest(1+r,1e-9))) filter (where r is not null)) ^ (252.0/count(r)))-1)*100 y, avg(r)/nullif(stddev(r),0)*sqrt(252) sh, min(ddv)*100 md, avg(inv)*100 iv from dd group by 1,2),
 f as (select p, k, case when y<0 then '−%'||replace(to_char(abs(y),'FM990.0'),'.',',') else '%'||replace(to_char(y,'FM990.0'),'.',',') end yy,
   case when sh<0 then '−'||replace(to_char(abs(sh),'FM90.00'),'.',',') else replace(to_char(sh,'FM90.00'),'.',',') end ss,
   '−%'||replace(to_char(abs(md),'FM990.0'),'.',',') mm, '%'||round(coalesce(iv,100)) ii from mt)
 select jsonb_agg(jsonb_build_object('title', case p when 'ana' then 'Tem 2013–2019 (ana dönem)' else '2020–Kas 2026 (kontrol dönemi)' end,
   'rows', jsonb_build_array(
     jsonb_build_array('Yıllık getiri', (select yy from f where f.p=q.p and k=p_b), (select yy from f where f.p=q.p and k=p_k)),
     jsonb_build_array('Sharpe', (select ss from f where f.p=q.p and k=p_b), (select ss from f where f.p=q.p and k=p_k)),
     jsonb_build_array('Max düşüş', (select mm from f where f.p=q.p and k=p_b), (select mm from f where f.p=q.p and k=p_k)),
     jsonb_build_array('Ort. pozisyon', (select ii from f where f.p=q.p and k=p_b), (select ii from f where f.p=q.p and k=p_k)))) order by p) into tb
 from (select distinct p from f) q;
 insert into test_tear(test_id, meta, series) values (p_test, jsonb_build_object('bh', p_bh, 'ctrl','2020-01','freq','aylık','note',p_note,'bucket',1,'tables',tb), s)
 on conflict (test_id) do update set meta=excluded.meta, series=excluded.series;
end $$;


--
-- Name: tests_lock_prereg(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.tests_lock_prereg() RETURNS trigger
    LANGUAGE plpgsql
    SET search_path TO 'public'
    AS $$
BEGIN
  IF OLD.result_at IS NOT NULL AND (
     NEW.strategy_id IS DISTINCT FROM OLD.strategy_id OR NEW.seq IS DISTINCT FROM OLD.seq OR
     NEW.stage IS DISTINCT FROM OLD.stage OR NEW.kind IS DISTINCT FROM OLD.kind OR
     NEW.parent_test_id IS DISTINCT FROM OLD.parent_test_id OR
     NEW.definition IS DISTINCT FROM OLD.definition OR NEW.universe IS DISTINCT FROM OLD.universe OR
     NEW.period_start IS DISTINCT FROM OLD.period_start OR NEW.period_end IS DISTINCT FROM OLD.period_end OR
     NEW.holdout_start IS DISTINCT FROM OLD.holdout_start OR NEW.holdout_end IS DISTINCT FROM OLD.holdout_end OR
     NEW.groups IS DISTINCT FROM OLD.groups OR NEW.measure IS DISTINCT FROM OLD.measure OR
     NEW.horizons IS DISTINCT FROM OLD.horizons OR NEW.costs IS DISTINCT FROM OLD.costs OR
     NEW.outlier_rule IS DISTINCT FROM OLD.outlier_rule OR NEW.prediction IS DISTINCT FROM OLD.prediction OR
     NEW.decision_rule IS DISTINCT FROM OLD.decision_rule OR NEW.prereg_at IS DISTINCT FROM OLD.prereg_at
  ) THEN
    RAISE EXCEPTION 'Sonuç girilmiş testin ön kayıt alanları değiştirilemez';
  END IF;
  RETURN NEW;
END $$;


--
-- Name: tests_no_delete(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.tests_no_delete() RETURNS trigger
    LANGUAGE plpgsql
    SET search_path TO 'public'
    AS $$
BEGIN RAISE EXCEPTION 'tests tablosundan satır silinemez'; END $$;


--
-- Name: tests_set_no(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.tests_set_no() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
begin
  update strategies set no=(select coalesce(max(no),0)+1 from strategies where coalesce(kind,'test')='test')
   where id=new.strategy_id and no is null and coalesce(kind,'test')='test';
  return new;
end $$;


--
-- Name: tl_mevduat_endeks_yenile(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.tl_mevduat_endeks_yenile() RETURNS jsonb
    LANGUAGE plpgsql
    SET statement_timeout TO '0'
    AS $$
-- 3 aylık vade dönüşü (yılda 4 kez bileşik): g = (1 + faiz×(1−stopaj)×91/365)^(gün/91) − 1; faiz = t'den önceki son haftalık TP.TRY.MT02
declare v_son date; v_n int;
begin
  select max(date) into v_son from macro_series where series_code = 'TP.TRY.MT02';
  with gun as (
    select d::date t from generate_series(date '2002-01-04', date '2009-12-31', interval '1 day') d where extract(isodow from d) < 6
    union
    select b.date from daily_bars b join symbols s on s.id = b.symbol_id
     where s.exchange = 'IS' and s.type = 'hisse' and b.date >= '2010-01-01' group by b.date having count(*) >= 20),
  g as (select t from gun where t <= least(v_son + 7, current_date)),
  f as (select g.t,
          case when g.t = date '2002-01-04' then (select value from macro_series where series_code='TP.TRY.MT02' and date = g.t)
               else (select m.value from macro_series m where m.series_code='TP.TRY.MT02' and m.date < g.t order by m.date desc limit 1) end faiz,
          (select s.oran from mevduat_stopaj s where s.baslangic <= g.t and (s.bitis is null or s.bitis >= g.t)) stopaj,
          g.t - lag(g.t) over (order by g.t) gun_farki
        from g),
  r as (select t, faiz::numeric faiz, stopaj,
          case when gun_farki is null then 0
               else round(power(1 + faiz::numeric/100 * (1 - stopaj) * 91 / 365, gun_farki::numeric / 91) - 1, 12) end net from f),
  e as (select t, faiz, stopaj, net, round(100 * exp(sum(ln(1 + net)) over (order by t)), 8) endeks from r)
  insert into tl_mevduat_endeks(tarih, faiz, stopaj, net_gunluk_getiri, endeks)
  select t, faiz, stopaj, net, endeks from e
  on conflict (tarih) do update set faiz = excluded.faiz, stopaj = excluded.stopaj, net_gunluk_getiri = excluded.net_gunluk_getiri, endeks = excluded.endeks
   where (tl_mevduat_endeks.faiz, tl_mevduat_endeks.stopaj, tl_mevduat_endeks.net_gunluk_getiri, tl_mevduat_endeks.endeks)
         is distinct from (excluded.faiz, excluded.stopaj, excluded.net_gunluk_getiri, excluded.endeks);
  get diagnostics v_n = row_count;
  return jsonb_build_object('degisen', v_n, 'son_haftalik', v_son, 'son_gun', (select max(tarih) from tl_mevduat_endeks), 'son_endeks', (select endeks from tl_mevduat_endeks order by tarih desc limit 1));
end $$;


--
-- Name: tln(bigint); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.tln(v bigint) RETURNS text
    LANGUAGE sql IMMUTABLE
    AS $$ select replace(to_char(v,'FM999,999'),',','.') $$;


--
-- Name: tlp(double precision); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.tlp(v double precision) RETURNS text
    LANGUAGE sql IMMUTABLE
    AS $$
 select case when v is null then '—' else (case when v<0 then '−' else '' end)||'%'||replace(to_char(abs(v)*100,'FM990.0'),'.',',') end $$;


--
-- Name: tm_step(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.tm_step() RETURNS integer
    LANGUAGE plpgsql
    AS $$
begin
  insert into tm_raw select q.ym, r.content::jsonb from tm_req2 q join net._http_response r on r.id=q.rid where r.status_code=200 and left(btrim(r.content),1)='{' on conflict do nothing;
  insert into tm_todo select q.ym from tm_req2 q join net._http_response r on r.id=q.rid where not (r.status_code=200 and left(btrim(r.content),1)='{');
  delete from tm_req2 q using net._http_response r where r.id=q.rid;
  with nx as (delete from tm_todo where ym = (select min(ym) from tm_todo) returning ym)
  insert into tm_req2 select ym, net.http_get('https://stocknewsapi.com/api/v1/top-mention?date='||to_char(ym,'MMDDYYYY')||'-'||to_char((ym + interval '1 month' - interval '1 day'),'MMDDYYYY')||'&token='||(select value from runner_settings where key='stocknews_api_key'), timeout_milliseconds:=30000) from nx;
  return (select count(*) from tm_todo)+(select count(*) from tm_req2);
end $$;


--
-- Name: tr_atr_rma_build(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.tr_atr_rma_build() RETURNS void
    LANGUAGE plpgsql
    SET statement_timeout TO '0'
    AS $$
declare s record; ds date[]; hs float8[]; ls float8[]; cs float8[]; i int; tr float8; a float8; n int;
begin
 for s in select distinct symbol_id from tr_atrx loop
  select array_agg(date order by date), array_agg(high*adj_close/close order by date), array_agg(low*adj_close/close order by date), array_agg(adj_close order by date)
   into ds, hs, ls, cs from daily_bars where symbol_id=s.symbol_id and date>='2021-01-01' and close>0 and adj_close>0;
  n := coalesce(array_length(ds,1),0); a := null;
  for i in 2..n loop
   tr := greatest(hs[i], cs[i-1]) - least(ls[i], cs[i-1]);
   if i <= 15 then a := coalesce(a,0) + tr/14.0; if i < 15 then continue; end if;
   else a := (a*13 + tr)/14.0; end if;
   if ds[i] >= '2021-11-18' then insert into tr_atr_rma values (s.symbol_id, ds[i], a) on conflict do nothing; end if;
  end loop;
 end loop;
 insert into runner_settings(key,value,updated_at) values('tr_atr_rma_done',now()::text,now()) on conflict (key) do update set value=excluded.value, updated_at=now();
end $$;


--
-- Name: tr_atr_rma_build2(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.tr_atr_rma_build2() RETURNS void
    LANGUAGE plpgsql
    SET statement_timeout TO '0'
    AS $$
declare s record; ds date[]; hs float8[]; ls float8[]; cs float8[]; i int; tr float8; a float8; n int;
begin
 for s in select id symbol_id from symbols where exchange='IS' and type='hisse' and id not in (select symbol_id from tr_flags where flag='hisse_degil') loop
  select array_agg(date order by date), array_agg(high*adj_close/close order by date), array_agg(low*adj_close/close order by date), array_agg(adj_close order by date)
   into ds, hs, ls, cs from daily_bars where symbol_id=s.symbol_id and date>='2012-06-01' and close>0 and adj_close>0;
  n := coalesce(array_length(ds,1),0); a := null;
  for i in 2..n loop
   tr := greatest(hs[i], cs[i-1]) - least(ls[i], cs[i-1]);
   if i <= 15 then a := coalesce(a,0) + tr/14.0; if i < 15 then continue; end if;
   else a := (a*13 + tr)/14.0; end if;
   if ds[i] >= '2013-01-01' and ds[i] < '2021-11-18' then insert into tr_atr_rma values (s.symbol_id, ds[i], a) on conflict do nothing; end if;
  end loop;
 end loop;
end $$;


--
-- Name: tr_bedelsiz_kap_al(text, jsonb); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.tr_bedelsiz_kap_al(p_token text, p_rows jsonb) RETURNS integer
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
begin raise exception 'kapali: tek kullanimlik tasima fonksiyonu (2026-12-23)'; end $$;


--
-- Name: tr_cap_tick(integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.tr_cap_tick(n integer DEFAULT 2) RETURNS integer
    LANGUAGE plpgsql
    SET statement_timeout TO '0'
    AS $$
declare k int;
begin
  -- yanıtları işle
  insert into tr_capinc(code, tarih, bedelli, bedelli_nominal, diger, bedelsiz_ik, bedelsiz_tem, sermaye)
  select q.code, nullif(x->>'tarih','')::timestamp::date, nullif(x->>'bedelliOran','')::numeric, nullif(x->>'bedelliNominalTutar','')::numeric, nullif(x->>'diger','')::numeric, nullif(x->>'bedelsizIKOran','')::numeric, nullif(x->>'bedelsizTemettuOran','')::numeric, nullif(x->>'bolunmeSonrasiSermaye','')::numeric
  from tr_cap_q q join net._http_response r on r.id=q.rid
  cross join lateral (select replace(substring(r.content from '\\"rows\\":(\[[^\]]*\])'), '\"', '"')::jsonb j) p
  cross join lateral jsonb_array_elements(coalesce(p.j,'[]'::jsonb)) x
  where not q.done and r.status_code=200 and nullif(x->>'tarih','') is not null on conflict do nothing;
  update tr_cap_q q set done=true, sc=r.status_code, nrows=coalesce(jsonb_array_length(replace(substring(r.content from '\\"rows\\":(\[[^\]]*\])'), '\"', '"')::jsonb),0)
   from net._http_response r where r.id=q.rid and not q.done and r.status_code in (200,404);
  update tr_cap_q q set rid=null, tries=tries+1, sc=r.status_code from net._http_response r where r.id=q.rid and not q.done and r.status_code not in (200,404);
  update tr_cap_q set done=true where tries>=4 and not done;
  update tr_cap_q q set rid = net.http_get('https://ekofin.net/sirket/detay/'||q.code||'/sermaye-arttirimlari', headers:='{"User-Agent":"Mozilla/5.0"}'::jsonb, timeout_milliseconds:=30000)
   where q.code in (select code from tr_cap_q where not done and rid is null order by code limit n);
  get diagnostics k = row_count;
  if k=0 and not exists (select 1 from tr_cap_q where not done) then perform cron.unschedule('tr-cap'); end if;
  return k;
end $$;


--
-- Name: tr_fetch_collect(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.tr_fetch_collect() RETURNS TABLE(kind text, status text, cnt bigint)
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare r record; b jsonb; m int;
begin
  for r in select f.req_id, f.symbol_id, f.kind, h.status_code, h.content, h.error_msg, h.timed_out
           from tr_fetch f join net._http_response h on h.id = f.req_id where f.status='gönderildi' loop
    begin
      if r.status_code = 200 then
        b := r.content::jsonb;
        if r.kind='eod' then
          if jsonb_typeof(b)='array' and jsonb_array_length(b) > 0 then m := ingest_daily_raw(r.symbol_id, b); else m := 0; end if;
        else
          insert into tr_raw(symbol_id, kind, body) values (r.symbol_id, r.kind, b) on conflict (symbol_id, kind) do update set body=excluded.body;
          m := case when jsonb_typeof(b)='array' then jsonb_array_length(b) else 0 end;
        end if;
        update tr_fetch set status='bitti', n=m where req_id=r.req_id;
      else
        update tr_fetch set status='hata', err=coalesce(r.status_code::text,'')||' '||coalesce(r.error_msg,'')||case when r.timed_out then ' timeout' else '' end where req_id=r.req_id;
      end if;
    exception when others then
      update tr_fetch set status='hata', err=sqlerrm where req_id=r.req_id;
    end;
  end loop;
  return query select f.kind, f.status, count(*) from tr_fetch f group by 1,2 order by 1,2;
end $$;


--
-- Name: tr_fetch_collect2(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.tr_fetch_collect2() RETURNS TABLE(o_kind text, o_status text, cnt bigint)
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare r record; b jsonb; m int;
begin
  for r in select f.req_id, f.symbol_id, f.kind as k, h.status_code, h.content, h.error_msg, h.timed_out
           from tr_fetch f join net._http_response h on h.id = f.req_id where f.status='gönderildi' loop
    begin
      if r.status_code = 200 then
        b := r.content::jsonb;
        if r.k='eod' then
          if jsonb_typeof(b)='array' and jsonb_array_length(b) > 0 then m := ingest_daily_raw(r.symbol_id, b); else m := 0; end if;
        else
          insert into tr_raw as t (symbol_id, kind, body) values (r.symbol_id, r.k, b) on conflict (symbol_id, kind) do update set body=excluded.body;
          m := case when jsonb_typeof(b)='array' then jsonb_array_length(b) else 0 end;
        end if;
        update tr_fetch set status='bitti', n=m where req_id=r.req_id;
      else
        update tr_fetch set status='hata', err=coalesce(r.status_code::text,'')||' '||coalesce(r.error_msg,'')||case when r.timed_out then ' timeout' else '' end where req_id=r.req_id;
      end if;
    exception when others then
      update tr_fetch set status='hata', err=sqlerrm where req_id=r.req_id;
    end;
  end loop;
  return query select f.kind, f.status, count(*) from tr_fetch f group by 1,2 order by 1,2;
end $$;


--
-- Name: tr_fetch_fire(text, bigint[], text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.tr_fetch_fire(p_kind text, p_ids bigint[], p_from text DEFAULT '2010-01-01'::text) RETURNS integer
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare k text; s record; rid bigint; n int := 0; u text;
begin
  select value into k from runner_settings where key='eodhd_api_key';
  if not eodhd_reserve(coalesce(array_length(p_ids,1),0)) then raise exception 'EODHD günlük kota dolu'; end if;
  for s in select id, code, exchange from symbols where id = any(p_ids) loop
    if p_kind='eod' then u := format('https://eodhd.com/api/eod/%s.%s?from=%s&fmt=json&api_token=%s', s.code, s.exchange, p_from, k);
    elsif p_kind='splits' then u := format('https://eodhd.com/api/splits/%s.%s?from=%s&fmt=json&api_token=%s', s.code, s.exchange, p_from, k);
    elsif p_kind='divs' then u := format('https://eodhd.com/api/div/%s.%s?from=%s&fmt=json&api_token=%s', s.code, s.exchange, p_from, k);
    end if;
    rid := net.http_get(url := u, timeout_milliseconds := 120000);
    insert into tr_fetch(req_id, symbol_id, kind) values (rid, s.id, p_kind)
    on conflict (req_id) do update set symbol_id = excluded.symbol_id, kind = excluded.kind, fired_at = now(), status = 'gönderildi', n = null, err = null;
    n := n + 1;
  end loop;
  return n;
end $$;


--
-- Name: tr_ff_tick(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.tr_ff_tick() RETURNS void
    LANGUAGE plpgsql
    AS $$
declare x date;
begin
  select d into x from tr_ff_q where sent is null order by d limit 1;
  if x is null then perform cron.unschedule('tr_ff_tick'); return; end if;
  update tr_ff_q set sent=now() where d=x;
  perform net.http_post(url:='https://vbarrmxzeqsldzboxvwb.supabase.co/functions/v1/vap_ff', body:=jsonb_build_object('date',x), headers:=jsonb_build_object('x-k','68483b29f5cd57fe5e7b3e34413e2f5272997bdf','Content-Type','application/json'), timeout_milliseconds:=120000);
end $$;


--
-- Name: tr_gece_collect(boolean); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.tr_gece_collect(p_refire boolean DEFAULT false) RETURNS jsonb
    LANGUAGE plpgsql
    AS $$
declare r record; b jsonb; m int; e jsonb; n_ok int := 0; n_err int := 0; n_bar int := 0; n_split int := 0; n_tatil int := 0; n_re int := 0;
        bugun date := (now() at time zone 'Europe/Istanbul')::date; aff bigint[] := '{}'; d date; ids bigint[];
begin
  for r in select f.req_id, f.symbol_id, f.kind as k, h.status_code, h.content, h.error_msg, h.timed_out
           from tr_fetch f join net._http_response h on h.id = f.req_id and h.created >= f.fired_at - interval '2 minutes'
           where f.status='gönderildi' and f.fired_at >= now() - interval '6 hours' loop
    begin
      if r.status_code = 200 then
        b := r.content::jsonb; m := 0;
        if r.k = 'eod' and jsonb_typeof(b) = 'array' then
          insert into daily_bars as t (symbol_id, date, open, high, low, close, adj_close, volume, split_factor, adj_factor, vol_factor)
          select r.symbol_id, (x->>'date')::date, (x->>'open')::float8, (x->>'high')::float8, (x->>'low')::float8,
                 (x->>'close')::float8, (x->>'adjusted_close')::float8, round((x->>'volume')::numeric)::bigint, 1, 1, 1
          from jsonb_array_elements(b) x
          where jsonb_typeof(x)='object' and x->>'date' ~ '^\d{4}-\d{2}-\d{2}' and (x->>'date')::date <= bugun
            and extract(isodow from (x->>'date')::date) < 6 and (x->>'close')::float8 > 0
          on conflict (symbol_id, date) do update set open=excluded.open, high=excluded.high, low=excluded.low,
            close=excluded.close, adj_close=excluded.adj_close, volume=excluded.volume
            where (t.open, t.high, t.low, t.close, t.volume) is distinct from (excluded.open, excluded.high, excluded.low, excluded.close, excluded.volume);
          get diagnostics m = row_count;
          n_bar := n_bar + m;
          update symbols s set last_date = x.l from (select max(date) l from daily_bars where symbol_id = r.symbol_id) x
            where s.id = r.symbol_id and s.last_date is distinct from x.l;
        elsif r.k = 'splits' and jsonb_typeof(b) = 'array' then
          for e in select * from jsonb_array_elements(b) loop
            if e->>'date' ~ '^\d{4}-\d{2}-\d{2}' and e->>'split' like '%/%'
               and not exists (select 1 from corp_splits c where c.symbol_id = r.symbol_id and c.date = (e->>'date')::date) then
              insert into corp_splits(symbol_id, date, ratio, factor, kind, vol_raw)
              values (r.symbol_id, (e->>'date')::date, e->>'split',
                      split_part(e->>'split','/',1)::float8 / nullif(split_part(e->>'split','/',2)::float8,0), split_kind(e->>'split'), false);
              aff := array_append(aff, r.symbol_id); m := m + 1; n_split := n_split + 1;
              insert into veri_log(kapsam, symbol_id, date, sorun, islem, gerekce, durum, kanit)
              values ('TR', r.symbol_id, (e->>'date')::date, 'EODHD yeni split/bedelli kaydı (gece işi)', 'corp_splits''e eklendi, adj_compute çalıştırıldı',
                      'Otomatik. EODHD bedelli artırımları da split diye kaydedebiliyor; İş Yatırım/TradingView ile kontrol edilmeli.', 'kontrol', e);
            end if;
          end loop;
        end if;
        update tr_fetch set status='bitti', n=m where req_id = r.req_id;
        n_ok := n_ok + 1;
      else
        update tr_fetch set status='hata', err=coalesce(r.status_code::text,'')||' '||coalesce(left(r.error_msg,80),'')||case when r.timed_out then ' timeout' else '' end where req_id = r.req_id;
        n_err := n_err + 1;
      end if;
    exception when others then
      update tr_fetch set status='hata', err=left(sqlerrm,200) where req_id = r.req_id;
      n_err := n_err + 1;
    end;
  end loop;

  -- Yeni split kaydı olan hisselerde düzeltme katsayıları yeniden hesaplanır.
  for r in select distinct unnest(aff) sid loop
    begin perform adj_compute(r.sid);
    exception when others then
      insert into veri_log(kapsam, symbol_id, sorun, islem, durum) values ('TR', r.sid, 'gece işi: adj_compute hata verdi', left(sqlerrm,300), 'acik');
    end;
  end loop;

  -- Tatil sahte barı: son 7 günde barların en az %90'ı sıfır hacimliyse o gün silinir (EODHD tatillere bar yazıyor).
  for d in select b2.date from daily_bars b2 join symbols s on s.id=b2.symbol_id and s.market='BIST hisse'
           where b2.date >= bugun - 7 group by b2.date having count(*) >= 300 and avg((coalesce(b2.volume,0)=0)::int) >= 0.9 loop
    delete from daily_bars b3 using symbols s where s.id=b3.symbol_id and s.market='BIST hisse' and b3.date = d;
    get diagnostics m = row_count; n_tatil := n_tatil + m;
    insert into veri_log(kapsam, date, sorun, islem, gerekce, durum) values ('TR', d, 'Tatil sahte barı (gece işi)', m||' bar silindi', 'Barların ≥%90''ı sıfır hacimli.', 'bitti');
    update symbols s set last_date = x.l from (select symbol_id, max(date) l from daily_bars group by 1) x where s.id=x.symbol_id and s.market='BIST hisse' and s.last_date is distinct from x.l;
  end loop;

  -- 429 vb. hata alan istekler bir kez daha gönderilir (dakikada en çok 250).
  if p_refire then
    for r in select f.kind k, array_agg(distinct f.symbol_id) ids from tr_fetch f
             where f.fired_at >= now() - interval '2 hours' group by f.kind, f.symbol_id having bool_and(f.status='hata') loop
      null;
    end loop;
    for r in select k, array_agg(sid) ids from (
               select f.kind k, f.symbol_id sid, row_number() over (partition by f.kind order by f.symbol_id) rn
               from tr_fetch f where f.fired_at >= now() - interval '2 hours' group by f.kind, f.symbol_id having bool_and(f.status='hata')) z
             where rn <= 125 group by k loop
      n_re := n_re + tr_fetch_fire(r.k, r.ids, (current_date - case when r.k='splits' then 10 else 7 end)::text);
    end loop;
  end if;
  return jsonb_build_object('ok', n_ok, 'hata', n_err, 'bar', n_bar, 'yeni_split', n_split, 'tatil_silinen', n_tatil, 'yeniden', n_re,
    'son_gun', (select max(b4.date) from daily_bars b4 join symbols s on s.id=b4.symbol_id and s.market='BIST hisse' where b4.date >= bugun - 10));
end $$;


--
-- Name: tr_gece_collect_divs(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.tr_gece_collect_divs() RETURNS jsonb
    LANGUAGE plpgsql
    AS $$
declare r record; b jsonb; e jsonb; n_yeni int := 0; n_cevap int := 0; aff bigint[] := '{}';
begin
  for r in select f.req_id, f.symbol_id, h.status_code, h.content
           from tr_fetch f join net._http_response h on h.id = f.req_id and h.created >= f.fired_at - interval '2 minutes'
           where f.kind = 'divs' and f.fired_at >= now() - interval '6 hours' and f.status in ('gönderildi','bitti') and f.err is null and h.status_code = 200 loop
    begin
      b := r.content::jsonb; n_cevap := n_cevap + 1;
      if jsonb_typeof(b) = 'array' then
        for e in select * from jsonb_array_elements(b) loop
          if e->>'date' ~ '^\d{4}-\d{2}-\d{2}' and coalesce((e->>'value')::float8, 0) > 0
             and not exists (select 1 from corp_divs c where c.symbol_id = r.symbol_id and c.date = (e->>'date')::date) then
            insert into corp_divs(symbol_id, date, value, adj_value, currency, pay_date)
            values (r.symbol_id, (e->>'date')::date, coalesce((e->>'unadjustedValue')::float8, (e->>'value')::float8), (e->>'value')::float8, e->>'currency',
                    case when e->>'paymentDate' ~ '^\d{4}-\d{2}-\d{2}' then (e->>'paymentDate')::date end);
            aff := array_append(aff, r.symbol_id); n_yeni := n_yeni + 1;
          end if;
        end loop;
      end if;
      update tr_fetch set status = 'bitti', err = 'divs_islendi' where req_id = r.req_id;
    exception when others then
      update tr_fetch set status = 'hata', err = left(sqlerrm, 200) where req_id = r.req_id;
    end;
  end loop;
  for r in select distinct unnest(aff) sid loop
    begin perform adj_compute(r.sid);
    exception when others then
      insert into veri_log(kapsam, symbol_id, sorun, islem, durum) values ('TR', r.sid, 'gece işi: temettü sonrası adj_compute hata verdi', left(sqlerrm,300), 'acik');
    end;
  end loop;
  if n_yeni > 0 then
    insert into veri_log(kapsam, sorun, islem, gerekce, durum, kanit)
    values ('TR', 'Yeni temettü kaydı (gece işi)', n_yeni||' temettü corp_divs''e eklendi, '||coalesce(array_length(aff,1),0)||' kayıt için adj_compute çalıştı', 'Otomatik (EODHD).', 'bitti',
            jsonb_build_object('hisseler', (select jsonb_agg(distinct s.code) from symbols s where s.id = any(aff))));
  end if;
  return jsonb_build_object('cevap', n_cevap, 'yeni_temettu', n_yeni);
end $$;


--
-- Name: tr_gece_fire(text, integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.tr_gece_fire(p_kind text, p_part integer) RETURNS integer
    LANGUAGE plpgsql
    AS $$
declare ids bigint[];
begin
  select array_agg(id) into ids from symbols
  where market='BIST hisse' and last_date >= current_date - 15 and id % 3 = p_part;
  if ids is null then return 0; end if;
  return tr_fetch_fire(p_kind, ids, (current_date - case p_kind when 'splits' then 10 when 'divs' then 30 else 7 end)::text);
end $$;


--
-- Name: tr_idx_roll(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.tr_idx_roll() RETURNS void
    LANGUAGE plpgsql
    AS $$
declare cur text[]; q date; qn date; ix text; ins text[]; outs text[]; r record;
begin
 truncate tr_idx_mem; truncate tr_idx_anom;
 foreach ix in array array['100','30'] loop
  select array_agg(code) into cur from tr_idx_anchor where idx=ix;
  qn := '2099-01-01';
  for q in select distinct period_start from tr_idx_chg order by 1 desc loop
   for r in select * from tr_idx_intra where idx=ix and eff>=q and eff<qn order by eff desc loop
     if not r.in_code = any(cur) then insert into tr_idx_anom values (ix,q,'intra_in',r.in_code,'dönem içi giren listede yok'); end if;
     if r.out_code = any(cur) then insert into tr_idx_anom values (ix,q,'intra_out',r.out_code,'dönem içi çıkan listede var'); end if;
     cur := array_remove(cur, r.in_code) || array(select r.out_code where not r.out_code = any(cur));
   end loop;
   insert into tr_idx_mem select ix,q,unnest(cur);
   select coalesce(array_agg(coalesce(m.new,c.code)) filter (where action='in'),'{}'),
          coalesce(array_agg(coalesce(m.new,c.code)) filter (where action='out'),'{}')
     into ins,outs from tr_idx_chg c left join tr_code_map m on m.old=c.code where idx=ix and period_start=q;
   insert into tr_idx_anom select ix,q,'in',x,'in ama listede yok' from unnest(ins) x where not x = any(cur);
   insert into tr_idx_anom select ix,q,'out',x,'out ama listede var' from unnest(outs) x where x = any(cur);
   cur := array(select x from unnest(cur) x where not x = any(ins)) || array(select x from unnest(outs) x where not x = any(cur));
   qn := q;
  end loop;
 end loop;
end $$;


--
-- Name: tr_isy_tick(integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.tr_isy_tick(n integer DEFAULT 6) RETURNS integer
    LANGUAGE plpgsql
    SET statement_timeout TO '0'
    AS $$
declare k int; inflight int;
begin
  insert into tr_isy(code, date, close, high, low, aof, vol_tl, adj_close, sermaye, pd, usdtry)
  select q.code, to_date(x->>'HGDG_TARIH','DD-MM-YYYY'), (x->>'HG_KAPANIS')::float8, (x->>'HG_MAX')::float8, (x->>'HG_MIN')::float8, (x->>'HG_AOF')::float8,
         (x->>'HG_HACIM')::float8, (x->>'HGDG_KAPANIS')::float8, (x->>'SERMAYE')::float8, (x->>'PD')::float8, (x->>'DD_DEGER')::float8
  from tr_isy_q q join net._http_response r on r.id=q.rid
  cross join lateral jsonb_array_elements(case when r.status_code=200 and left(r.content,1)='{' then coalesce(r.content::jsonb->'value','[]'::jsonb) else '[]'::jsonb end) x
  where not q.done and r.status_code=200
  on conflict do nothing;
  update tr_isy_q q set done=true, sc=r.status_code,
    nrows = case when left(r.content,1)='{' then coalesce(jsonb_array_length(r.content::jsonb->'value'),0) else 0 end
  from net._http_response r where r.id=q.rid and not q.done and r.status_code=200;
  update tr_isy_q q set rid=null, tries=tries+1, sc=r.status_code
  from net._http_response r where r.id=q.rid and not q.done and (r.status_code is null or r.status_code<>200);
  update tr_isy_q set done=true where tries>=4 and not done;
  select count(*) into inflight from tr_isy_q q where not done and rid is not null and not exists (select 1 from net._http_response r where r.id=q.rid);
  update tr_isy_q q set rid = net.http_get('https://www.isyatirim.com.tr/_layouts/15/Isyatirim.Website/Common/Data.aspx/HisseTekil?hisse='||q.code||'&startdate=01-01-2010&enddate=20-11-2026', timeout_milliseconds:=150000)
   where q.code in (select code from tr_isy_q where not done and rid is null order by code limit greatest(n-inflight,0));
  get diagnostics k = row_count;
  return k;
end $$;


--
-- Name: tr_manip2_build(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.tr_manip2_build() RETURNS void
    LANGUAGE plpgsql
    SET statement_timeout TO '0'
    AS $$
begin
 perform tr_atr_rma_build2();
 insert into tr_mh
 select symbol_id, date, h, l, ((h-ma50)/ma50)/(atr/h) from (
   select x.symbol_id, x.date, x.high*x.adj_close/x.close h, x.low*x.adj_close/x.close l, r.atr,
     avg(x.adj_close) over w ma50, count(*) over w n50
   from daily_bars x join tr_atr_rma r on r.symbol_id=x.symbol_id and r.date=x.date
   where x.close>0 and x.adj_close>0
   window w as (partition by x.symbol_id order by x.date rows between 49 preceding and current row)) z
 where n50=50 and atr>0 on conflict do nothing;
 insert into runner_settings(key,value,updated_at) values('tr_manip2_mh_done',now()::text,now()) on conflict (key) do update set value=excluded.value, updated_at=now();
end $$;


--
-- Name: tr_manip2_excl_build(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.tr_manip2_excl_build() RETURNS void
    LANGUAGE plpgsql
    SET statement_timeout TO '0'
    AS $$
declare t record; e date; last_end date; cur_sym bigint := -1;
begin
 create temp table m on commit drop as
 select symbol_id, date, mult_h, (mult_h>=10) f,
   (l > lag(h) over w or h < lag(l) over w) g,
   row_number() over w rn,
   sum((mult_h>=10)::int) over (w rows between 60 preceding and 1 preceding) c60
 from tr_mh window w as (partition by symbol_id order by date);
 create temp table runs on commit drop as
 select *, rn - row_number() over (partition by symbol_id order by date) grp from m where f;
 create temp table trig on commit drop as
 select symbol_id, min(date) d, max(mult) mx, max(gs) gs from (
   select symbol_id, grp, date, max(mult_h) over w mult,
     count(*) over w k, avg(coalesce(g,false)::int) over w gs
   from runs window w as (partition by symbol_id, grp order by date)) z
 where k>=10 and gs>=0.2 group by symbol_id, grp;
 for t in select * from trig order by symbol_id, d loop
   if t.symbol_id <> cur_sym then cur_sym := t.symbol_id; last_end := null; end if;
   if last_end is not null and t.d <= last_end then continue; end if;
   select min(date) into e from m where m.symbol_id=t.symbol_id and m.date >= (t.d + interval '6 months')::date and coalesce(m.c60,0)=0;
   insert into tr_manip_excl2 values (t.symbol_id, (select code from symbols where id=t.symbol_id), t.d, e, t.mx, t.gs);
   last_end := coalesce(e, '9999-01-01');
 end loop;
 insert into runner_settings(key,value,updated_at) values('tr_manip2_excl_done',now()::text,now()) on conflict (key) do update set value=excluded.value, updated_at=now();
end $$;


--
-- Name: tr_manip_build(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.tr_manip_build() RETURNS integer
    LANGUAGE plpgsql
    AS $$
declare r record; st date; n int := 0; cur_sym bigint := null;
begin
  delete from tr_manip_excl where symbol_id is not null;
  for r in select l.symbol_id, l.date,
             sum(coalesce(l.lu,false)::int) over (partition by l.symbol_id order by l.date rows 9 preceding) lu10,
             sum(coalesce(l.lk,false)::int) over (partition by l.symbol_id order by l.date rows 59 preceding) lk60
           from tr_lock l order by l.symbol_id, l.date loop
    if cur_sym is distinct from r.symbol_id then
      if st is not null then insert into tr_manip_excl values (cur_sym, null, st, null); n:=n+1; end if;
      cur_sym := r.symbol_id; st := null;
    end if;
    if st is null then
      if r.lu10 >= 5 and r.date >= '2013-01-01' then st := r.date; end if;
    else
      if r.date >= st + interval '6 months' and r.lk60 = 0 then
        insert into tr_manip_excl values (r.symbol_id, null, st, r.date); n:=n+1; st := null;
      end if;
    end if;
  end loop;
  if st is not null then insert into tr_manip_excl values (cur_sym, null, st, null); n:=n+1; end if;
  update tr_manip_excl e set code=y.code from symbols y where y.id=e.symbol_id;
  return n;
end $$;


--
-- Name: tr_pd_baslat(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.tr_pd_baslat() RETURNS integer
    LANGUAGE plpgsql
    AS $$
declare v_n int;
begin
  insert into public.tr_pd_istek(code,durum,deneme) select code,'bekliyor',0 from public.sirket_bilgi where pazar='TR'
  on conflict (code) do update set durum='bekliyor', deneme=0, hata=null, req=null, veri_tarihi=null;
  get diagnostics v_n = row_count; return v_n;
end $$;


--
-- Name: tr_pd_collect(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.tr_pd_collect() RETURNS jsonb
    LANGUAGE plpgsql
    AS $$
-- BIST piyasa değeri: İş Yatırım HisseTekil (PD alanı, TL). sirket_bilgi.piyasa_degeri = son günün PD'si; günlük satırlar tr_isy'ye de eklenir.
declare r record; v_pd numeric; v_d date; v_ok int := 0; v_h int := 0; v_buyuk int := 0; v_eski numeric; v_kalan int;
begin
  for r in select i.*, h.status_code st, h.content c, h.error_msg em from public.tr_pd_istek i
           join net._http_response h on h.id=i.req and h.created >= i.at - interval '2 minutes' where i.durum='gonderildi' loop
    begin
      if r.st is distinct from 200 or left(r.c,1) <> '{' then raise exception 'HTTP % %', r.st, left(coalesce(r.c,''),60); end if;
      insert into public.tr_isy(code, date, close, high, low, aof, vol_tl, adj_close, sermaye, pd, usdtry)
      select r.code, to_date(x->>'HGDG_TARIH','DD-MM-YYYY'), (x->>'HG_KAPANIS')::float8, (x->>'HG_MAX')::float8, (x->>'HG_MIN')::float8, (x->>'HG_AOF')::float8,
             (x->>'HG_HACIM')::float8, (x->>'HGDG_KAPANIS')::float8, (x->>'SERMAYE')::float8, (x->>'PD')::float8, (x->>'DD_DEGER')::float8
      from jsonb_array_elements(coalesce(r.c::jsonb->'value','[]'::jsonb)) x on conflict do nothing;
      select (x->>'PD')::numeric, to_date(x->>'HGDG_TARIH','DD-MM-YYYY') into v_pd, v_d
      from jsonb_array_elements(coalesce(r.c::jsonb->'value','[]'::jsonb)) x where (x->>'PD')::numeric > 0
      order by to_date(x->>'HGDG_TARIH','DD-MM-YYYY') desc limit 1;
      if v_pd is null then
        update public.tr_pd_istek set durum='bos', hata='son 10 günde veri yok' where code=r.code; v_h := v_h+1; continue;
      end if;
      select piyasa_degeri into v_eski from public.sirket_bilgi where pazar='TR' and code=r.code;
      if v_eski > 0 and (v_pd/v_eski > 2 or v_pd/v_eski < 0.5) then v_buyuk := v_buyuk+1; end if;
      update public.sirket_bilgi set piyasa_degeri=v_pd, guncelleme=now() where pazar='TR' and code=r.code;
      update public.tr_pd_istek set durum='bitti', veri_tarihi=v_d, hata=null where code=r.code; v_ok := v_ok+1;
    exception when others then
      update public.tr_pd_istek set durum=case when r.deneme>=3 then 'hata' else 'bekliyor' end, hata=left(coalesce(r.em,sqlerrm),150) where code=r.code; v_h := v_h+1;
    end;
  end loop;
  select count(*) into v_kalan from public.tr_pd_istek where durum in ('bekliyor','gonderildi');
  if v_ok > 0 and v_kalan = 0 then
    insert into public.veri_log(at,kapsam,sorun,kanit,islem,gerekce,durum)
    select now(),'sirket_bilgi','Haftalık piyasa değeri yenileme (BIST)',jsonb_build_object('bitti',count(*) filter(where durum='bitti'),'bos',count(*) filter(where durum='bos'),'hata',count(*) filter(where durum='hata'),'iki_kattan_fazla_degisen_son_tur',v_buyuk),'piyasa_degeri ← İş Yatırım HisseTekil PD','gece işi','tamam' from public.tr_pd_istek;
  end if;
  return jsonb_build_object('bitti',v_ok,'sorun',v_h,'buyuk_degisim',v_buyuk,'kalan',v_kalan);
end $$;


--
-- Name: tr_pd_fire(integer, numeric); Type: PROCEDURE; Schema: public; Owner: -
--

CREATE PROCEDURE public.tr_pd_fire(IN p_n integer DEFAULT 320, IN p_bekle numeric DEFAULT 0.3)
    LANGUAGE plpgsql
    AS $$
declare r record; v_id bigint;
begin
  for r in select code from public.tr_pd_istek where durum='bekliyor' order by code limit p_n loop
    v_id := net.http_get('https://www.isyatirim.com.tr/_layouts/15/Isyatirim.Website/Common/Data.aspx/HisseTekil?hisse='||r.code||'&startdate='||to_char(current_date-10,'DD-MM-YYYY')||'&enddate='||to_char(current_date,'DD-MM-YYYY'), timeout_milliseconds := 60000);
    update public.tr_pd_istek set req=v_id, at=now(), durum='gonderildi', deneme=deneme+1 where code=r.code;
    commit;
    perform pg_sleep(p_bekle);
  end loop;
end $$;


--
-- Name: trim_dead(bigint); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.trim_dead(p_symbol bigint) RETURNS integer
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare sp_from date; sp_to date; n1 int := 0; n2 int := 0; med float8;
begin
  select min(date_from), max(coalesce(date_to,'2999-01-01')) into sp_from, sp_to from sp500_periods where symbol_id=p_symbol;
  if sp_from is null then return 0; end if;
  -- üyelik sırasındaki medyan hacmin %1'inden az hacim de "ölü" sayılır
  select percentile_cont(0.5) within group (order by d.volume) into med from daily_bars d
    join sp500_periods p on p.symbol_id=d.symbol_id and d.date between p.date_from and coalesce(p.date_to,'2999-01-01') where d.symbol_id=p_symbol;
  med := coalesce(med, 0);
  with w as (select date,
      avg(case when coalesce(volume,0)=0 or high=low then 1 else 0 end) over (order by date rows between current row and 59 following) dead_f,
      avg(case when coalesce(volume,0)=0 or high=low then 1 else 0 end) over (order by date rows between 59 preceding and current row) dead_b
    from daily_bars where symbol_id=p_symbol),
  x as (select date,
      min(case when dead_f > 0.5 then 1 else 0 end) over (order by date desc rows between unbounded preceding and current row) tail,
      min(case when dead_b > 0.5 then 1 else 0 end) over (order by date rows between unbounded preceding and current row) head
    from w),
  del as (delete from daily_bars d using x where d.symbol_id=p_symbol and d.date=x.date
          and ((x.tail=1 and x.date > sp_to) or (x.head=1 and x.date < sp_from)) returning 1)
  select count(*) into n1 from del;
  -- Üyelik bittikten sonra ≥180 günlük veri boşluğu varsa boşluktan sonrası başka menkul sayılır
  with g as (select date, date - lag(date) over (order by date) gap from daily_bars where symbol_id=p_symbol),
  cut as (select min(date) d from g where gap >= 180 and date > sp_to),
  del2 as (delete from daily_bars where symbol_id=p_symbol and date >= (select d from cut) returning 1)
  select count(*) into n2 from del2;
  n1 := n1 + n2;
  if n1 > 0 then
    insert into data_loads(table_name, source, symbol_id, row_count) values ('daily_bars', 'trim_dead: üyelik dışı çöp baş/kuyruk silindi', p_symbol, -n1);
  end if;
  return n1;
end $$;


--
-- Name: trn(double precision); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.trn(x double precision) RETURNS text
    LANGUAGE sql IMMUTABLE
    AS $$ select case when x<0 then '−' else '' end || replace(to_char(abs(x), 'FM990.00'),'.',',') $$;


--
-- Name: trp(double precision, integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.trp(x double precision, d integer DEFAULT 1) RETURNS text
    LANGUAGE sql IMMUTABLE
    AS $$ select case when x<0 then '−%' else '%' end || replace(to_char(abs(x)*100, 'FM9990.'||repeat('0',d)),'.',',') $$;


--
-- Name: tv_fill(bigint, bigint[], double precision[], double precision[], double precision[], double precision[], double precision[], boolean, double precision, date); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.tv_fill(p_symbol bigint, p_t bigint[], p_o double precision[], p_h double precision[], p_l double precision[], p_c double precision[], p_v double precision[], p_split_adj boolean DEFAULT true, p_k double precision DEFAULT NULL::double precision, p_ref date DEFAULT NULL::date) RETURNS text
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
-- TradingView (yalnız split düzeltmeli) barlarıyla EODHD'nin bayat (0 hacim) dönemini doldurur (Efe onayı 2026-11-08).
-- Ölçek: penceredeki TV ile bizim ham fiyatın 0 hacimli olmayan ortak günündeki oranı (yoksa pencereden sonraki ilk ortak gün);
-- pencere içindeki split'ler için o tarihten öncesi split oranıyla çarpılır. Hacim TV'den (split düzeltmeli, EODHD ile aynı ölçek).
declare d0 date; d1 date; ref date; k float8; del int; n int;
begin
  drop table if exists _tv; create temp table _tv as
    select (to_timestamp(t) at time zone 'UTC')::date d, o, h, l, c, v from unnest(p_t, p_o, p_h, p_l, p_c, p_v) x(t, o, h, l, c, v);
  select min(d), max(d) into d0, d1 from _tv;
  -- referans gün: TV'de ve bizde (hacimli) olan, pencere içindeki son gün ya da pencereden sonraki ilk gün
  select b.date, b.close / t.c into ref, k from daily_bars b join _tv t on t.d = b.date
    where b.symbol_id = p_symbol and coalesce(b.volume,0) > 0 order by b.date desc limit 1;
  if ref is null and p_k is not null then ref := p_ref; k := p_k; end if;
  if ref is null then raise exception 'ortak hacimli gün yok (%)', p_symbol; end if;
  with dd as (delete from daily_bars b using _tv t where b.symbol_id = p_symbol and b.date = t.d and coalesce(b.volume,0) = 0 returning b.*)
  insert into daily_bars_deleted select dd.*, now(), 'TradingView ile değiştirildi (bayat 0 hacim bar)' from dd;
  get diagnostics del = row_count;
  insert into daily_bars(symbol_id, date, open, high, low, close, adj_close, volume)
  select p_symbol, t.d, t.o*k*f.m, t.h*k*f.m, t.l*k*f.m, t.c*k*f.m, null, round(t.v)::bigint
  from _tv t cross join lateral (select coalesce(exp(sum(ln(c.factor))),1) m from corp_splits c where c.symbol_id = p_symbol and c.date > t.d and c.date <= ref and c.in_price and p_split_adj) f
  where not exists (select 1 from daily_bars b where b.symbol_id = p_symbol and b.date = t.d);
  get diagnostics n = row_count;
  insert into tv_fill_log(symbol_id, d0, d1, n, ref_date, k, deleted) values (p_symbol, d0, d1, n, ref, k, del);
  return format('eklendi %s, silindi %s, ref %s, k %s', n, del, ref, round(k::numeric,4));
end $$;


--
-- Name: uni_russell_year(integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.uni_russell_year(y integer) RETURNS integer
    LANGUAGE plpgsql
    AS $$
declare rd date; k numeric; n int; cap numeric := case when y<2018 then 1.2e12 when y<2023 then 3.5e12 else 6e12 end;
begin
 delete from uni_russell where yr=y;
 select max(date) into rd from daily_bars where symbol_id=50659 and date between make_date(y,5,1) and make_date(y,5,31);
 drop table if exists _c;
 create temp table _c as
 select u.symbol_id, b.close px,
   (select h.shares from shares_history h where h.symbol_id=u.symbol_id and h.date<=rd and h.date>rd-730 order by h.date desc limit 1)
     / coalesce((select exp(sum(ln(sp.ratio))) from swing_splits sp where sp.symbol_id=u.symbol_id and sp.split_date>rd and sp.ratio>0),1) sh,
   (select l.med_nom from us_liq_year l where l.symbol_id=u.symbol_id and l.yr=y-1) nom
 from us_universe u join daily_bars b on b.symbol_id=u.symbol_id and b.date=rd
 where (u.sinif like 'ABD şirketi%' or u.sinif in ('yabancı (ISIN)','yabancı (isim)')) and b.close>=1 and b.close<100000;
 delete from _c c using us_dup_pairs p, _c c2 where p.keep and ((p.a=c.symbol_id and p.b=c2.symbol_id) or (p.b=c.symbol_id and p.a=c2.symbol_id)) and coalesce(c.nom,0) < coalesce(c2.nom,0);
 delete from _c where sh>0 and (px*sh > cap or px*sh < 1e6);
 select percentile_cont(0.5) within group (order by px*sh/nom) into k from _c where sh>0 and nom>0;
 insert into uni_russell(symbol_id,yr,rdate,px,mcap,imputed,rnk,grp)
 select symbol_id, y, rd, px, m, imp, r, case when r<=1000 then 'R1000' when r<=3000 then 'R2000' else 'disi' end from (
   select symbol_id, px, m, imp, row_number() over (order by m desc nulls last) r from (
     select symbol_id, px, case when sh>0 then px*sh else least(nom*k, 2e11) end m, not coalesce(sh>0,false) imp from _c where sh>0 or nom>0) q) z;
 get diagnostics n=row_count; return n;
end $$;


--
-- Name: unit_fix(bigint, text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.unit_fix(p_symbol bigint, p_av text) RETURNS integer
    LANGUAGE plpgsql
    AS $$
declare j record; n int := 0; ml date; mr date; our_l float8; our_r float8; av_l float8; av_r float8; k float8; dfrom date; dto date;
begin
  -- 2026-11-12: EODHD birim hatası (sent/dolar, ~100x/1000x). Split'le açıklanamayan >20x günlük sıçramada hangi tarafın yanlış olduğunu
  -- Alpha Vantage ay sonu ham kapanışıyla (av_m.cl) belirler, yanlış dönemi AV'ye ölçekler. Kayıt: unit_fix_log.
  for j in select date, close, pc, prev_d from (select date, close, lag(close) over (order by date) pc, lag(date) over (order by date) prev_d from daily_bars where symbol_id=p_symbol and close>0) x
           where pc>0 and (close/pc > 20 or close/pc < 0.05)
             and not exists (select 1 from corp_splits s where s.symbol_id=p_symbol and s.kind='split' and s.in_price and abs(s.date - x.date) <= 5) order by date loop
    ml := (date_trunc('month', j.prev_d) - interval '1 day')::date;  -- sıçramadan önceki ay sonu
    mr := (date_trunc('month', j.date) + interval '1 month' - interval '1 day')::date; -- sıçrama ayının sonu
    select close into our_l from daily_bars where symbol_id=p_symbol and date<=ml order by date desc limit 1;
    select close into our_r from daily_bars where symbol_id=p_symbol and date<=mr order by date desc limit 1;
    select cl into av_l from av_m where av_code=p_av and m=date_trunc('month',ml)::date;
    select cl into av_r from av_m where av_code=p_av and m=date_trunc('month',mr)::date;
    if av_l is null or av_r is null or our_l is null or our_r is null then continue; end if;
    if abs(ln(our_l/av_l)) > ln(5) and abs(ln(our_r/av_r)) < ln(2) then
      k := av_l/our_l; select coalesce(max(date)+0, '1900-01-01') into dfrom from (select date from daily_bars where 1=0) z; dfrom := '1900-01-01'; dto := j.prev_d;
      insert into unit_fix_log values (p_symbol, j.date, 'önce', k, dfrom, dto);
    elsif abs(ln(our_r/av_r)) > ln(5) and abs(ln(our_l/av_l)) < ln(2) then
      k := av_r/our_r; dfrom := j.date; dto := '2999-12-31';
      insert into unit_fix_log values (p_symbol, j.date, 'sonra', k, dfrom, dto);
    else continue; end if;
    update daily_bars set open=open*k, high=high*k, low=low*k, close=close*k, volume=round(volume/k)
      where symbol_id=p_symbol and date between dfrom and dto;
    n := n+1;
    exit; -- bir seferde tek düzeltme; tekrar çağrılır
  end loop;
  return n;
end $$;


--
-- Name: us_breadth_step(integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.us_breadth_step(p_n integer DEFAULT 150) RETURNS integer
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare ids bigint[]; begin
  select array_agg(symbol_id) into ids from (select symbol_id from us_breadth_todo where not done order by symbol_id limit p_n for update skip locked) x;
  if ids is null then return 0; end if;
  insert into us_breadth(date, n, above200, hi52, lo52)
  select date, count(*), count(*) filter (where adj_close > ma200), count(*) filter (where adj_close >= hi), count(*) filter (where adj_close <= lo)
  from (
    select date, adj_close, close, volume,
      avg(adj_close) over w200 ma200, max(adj_close) over w252 hi, min(adj_close) over w252 lo,
      count(*) over w252 c
    from daily_bars where symbol_id = any(ids) and date >= '1989-01-01' and adj_close > 0
    window w200 as (partition by symbol_id order by date rows 199 preceding),
           w252 as (partition by symbol_id order by date rows 251 preceding)
  ) t where date >= '1990-01-01' and c = 252 and close >= 1 and volume > 0
  group by date
  on conflict (date) do update set n = us_breadth.n + excluded.n, above200 = us_breadth.above200 + excluded.above200,
    hi52 = us_breadth.hi52 + excluded.hi52, lo52 = us_breadth.lo52 + excluded.lo52;
  update us_breadth_todo set done = true where symbol_id = any(ids);
  return array_length(ids,1);
end $$;


--
-- Name: us_chk_build(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.us_chk_build() RETURNS integer
    LANGUAGE plpgsql
    AS $$
begin
  drop table if exists us_me;
  create table us_me as
  with me as (select max(b.date) d from daily_bars b join symbols x on x.id=b.symbol_id where x.code='SPY' and b.date>='1999-05-01' group by date_trunc('month', b.date)),
  mem as (select distinct permaticker from us_univ)
  select s.permaticker, s.date, s.closeadj from sh_sep s join me on me.d=s.date where s.permaticker in (select permaticker from mem);
  create index on us_me(permaticker, date);
  drop table if exists us_chk_m;
  create table us_chk_m as
  with me as (select distinct date from us_me),
  mm as (select date, lag(date) over (order by date) pd from me),
  r as (select u.tier, mm.date, u.permaticker,
          coalesce(e1.closeadj, (select z.closeadj from sh_sep z where z.permaticker=u.permaticker and z.date<=mm.date order by z.date desc limit 1)) / e0.closeadj - 1 ret
        from us_univ u join mm on mm.date > make_date(u.year,7,1) and mm.date <= make_date(u.year+1,7,1) and mm.pd >= make_date(u.year,6,1)
        join us_me e0 on e0.permaticker=u.permaticker and e0.date=mm.pd
        left join us_me e1 on e1.permaticker=u.permaticker and e1.date=mm.date
        where (u.cikis is null or u.cikis > mm.pd))
  select tier, date, avg(ret) ew, count(*) n from r where ret between -0.95 and 10 group by 1,2;
  insert into runner_settings(key,value,updated_at) values ('us_chk_done', now()::text, now()) on conflict (key) do update set value=excluded.value, updated_at=now();
  return 1;
end $$;


--
-- Name: us_liq_step(integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.us_liq_step(p_n integer DEFAULT 100) RETURNS integer
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare ids bigint[]; begin
  select array_agg(symbol_id) into ids from (select symbol_id from us_liq_todo where not done order by symbol_id limit p_n for update skip locked) x;
  if ids is null then return 0; end if;
  insert into us_liq_year(symbol_id, yr, days, traded, med_nom)
  select symbol_id, extract(year from date)::int, count(*), count(*) filter (where volume>0),
    percentile_cont(0.5) within group (order by close::float8*volume::float8)
  from daily_bars where symbol_id = any(ids) and date >= '1989-01-01' group by 1,2
  on conflict do nothing;
  update us_liq_todo set done=true where symbol_id = any(ids);
  return array_length(ids,1);
end $$;


--
-- Name: us_old_del_tick(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.us_old_del_tick() RETURNS integer
    LANGUAGE plpgsql
    AS $$
declare v_ids bigint[]; v_n int;
begin
  select array_agg(symbol_id) into v_ids from (select symbol_id from us_old_del_q where not done order by symbol_id limit 150) z;
  if v_ids is null then perform cron.unschedule('us-old-del'); return 0; end if;
  delete from daily_bars where symbol_id = any(v_ids);
  get diagnostics v_n = row_count;
  update us_old_del_q set done=true where symbol_id = any(v_ids);
  return v_n;
end $$;


--
-- Name: us_univ_all(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.us_univ_all() RETURNS integer
    LANGUAGE plpgsql
    AS $$
declare y int;
begin
  for y in 1999..2026 loop perform us_univ_build(y); end loop;
  insert into runner_settings(key,value,updated_at) values ('us_univ_done', now()::text, now()) on conflict (key) do update set value=excluded.value, updated_at=now();
  return 1;
end $$;


--
-- Name: us_univ_build(integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.us_univ_build(p_year integer) RETURNS integer
    LANGUAGE plpgsql
    AS $_$
-- 19 Kasım 2026: Sharadar ile ABD evreni. Kurallar eski rank_ms2 ile aynı (Efe: "şu an kullandığımız neyse aynısı"):
-- rd = mayıs son işlem günü; 1 Temmuz–30 Haziran geçerli. S&P 500 = gerçek üyelik (tier 'sp500').
-- Mid/small/micro: o gün S&P 500 üyesi olmayan, Domestic Common Stock (+Primary/Secondary) hisseler; SPAC (SIC 6770), fon/BDC (6726), emtia/ABS (6221, 6189), LP/MLP hariç.
-- Aynı şirketten (CIK) tek hisse: en yüksek nominal hacim. Mid 800 + small 2000: ham fiyat > $5, 20 gün ort. nominal hacim ≥ 1M$. Micro: sonraki 2000, nominal hacim ≥ 250 bin $, piyasa değeri < 300M$.
-- Çıkış: yıl içinde ham kapanışın ilk $0,10 altına düştüğü gün ya da son fiyat günü.
declare rd date; n int;
begin
  select max(date) into rd from sh_mcap where extract(year from date)=p_year;
  if rd is null then return 0; end if;
  delete from us_univ where year=p_year;
  with sp as (select permaticker from sh_sp_members(rd)),
  cand as (select t.permaticker, t.ticker, coalesce(t.cik, -t.permaticker) cik from sh_tickers2 t
     where t.category in ('Domestic Common Stock','Domestic Common Stock Primary Class','Domestic Common Stock Secondary Class')
       and coalesce(t.siccode,'') not in ('6770','6726','6221','6189')
       and t.name !~* '(\mL\.?P\.?$|\mLP\M|limited partnership)'),
  px as (select c.*, s.closeunadj close, m.mcap,
          (select avg(q.close*q.volume) from (select z.close, z.volume from sh_sep z where z.permaticker=c.permaticker and z.date<=rd and z.date>rd-40 order by z.date desc limit 20) q) adv
        from cand c join sh_sep s on s.permaticker=c.permaticker and s.date=rd
        join sh_mcap m on m.permaticker=c.permaticker and m.date=rd
        where m.mcap > 0 and s.closeunadj > 0),
  sps as (insert into us_univ(year, rank_date, permaticker, ticker, cik, close, mcap, adv, tier, rk)
          select p_year, rd, px.permaticker, px.ticker, px.cik, px.close, px.mcap, px.adv, 'sp500', null from px where px.permaticker in (select permaticker from sp) returning 1),
  nonsp as (select * from px where permaticker not in (select permaticker from sp) and cik not in (select cik from px where permaticker in (select permaticker from sp))),
  one as (select distinct on (cik) * from nonsp order by cik, adv desc nulls last),
  ms as (select permaticker, row_number() over (order by mcap desc) rk from one where close>5 and adv>=1e6),
  top as (select permaticker, rk from ms where rk<=2800),
  mi as (select permaticker, (select count(*) from top) + row_number() over (order by mcap desc) rk from one where adv>=2.5e5 and mcap<3e8 and permaticker not in (select permaticker from top))
  insert into us_univ(year, rank_date, permaticker, ticker, cik, close, mcap, adv, tier, rk)
  select p_year, rd, one.permaticker, one.ticker, one.cik, one.close, one.mcap, one.adv,
    case when t.rk<=800 then 'mid' when t.rk is not null then 'small' else 'micro' end, coalesce(t.rk, mi.rk)
  from one left join top t on t.permaticker=one.permaticker left join mi on mi.permaticker=one.permaticker
  where t.permaticker is not null or mi.rk <= (select count(*) from top) + 2000;
  -- çıkış günü
  update us_univ u set cikis = least(
     (select min(z.date) from sh_sep z where z.permaticker=u.permaticker and z.date > rd and z.date <= make_date(p_year+1,6,30) and z.closeunadj < 0.10),
     (select max(z.date) from sh_sep z where z.permaticker=u.permaticker and z.date <= make_date(p_year+1,6,30)) )
   where u.year=p_year;
  update us_univ set cikis=null where year=p_year and cikis >= make_date(p_year+1,6,30) - 7 and cikis is not null and cikis = (select max(z.date) from sh_sep z where z.permaticker=us_univ.permaticker and z.date <= make_date(p_year+1,6,30)) and cikis >= make_date(p_year+1,6,23);
  select count(*) into n from us_univ where year=p_year;
  return n;
end $_$;


--
-- Name: v3_tear(text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.v3_tear(p_side text) RETURNS jsonb
    LANGUAGE sql
    AS $$
with q as (select rm, exp(sum(ln(1+strat)) over (order by rm)) eq, exp(sum(ln(1+bench)) over (order by rm)) beq, on_strat from v3_m where side=p_side),
d as (select *, eq/max(eq) over (order by rm)-1 dd, beq/max(beq) over (order by rm)-1 bdd from q)
select jsonb_build_object('x', jsonb_agg(to_char(rm,'YYYY-MM') order by rm), 'eq', jsonb_agg(round(eq::numeric,4) order by rm), 'beq', jsonb_agg(round(beq::numeric,4) order by rm),
 'dd', jsonb_agg(round(dd::numeric,4) order by rm), 'bdd', jsonb_agg(round(bdd::numeric,4) order by rm), 'pos', jsonb_agg(case when on_strat then 0.5 else 0 end order by rm)) from d $$;


--
-- Name: vix_collect(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.vix_collect() RETURNS jsonb
    LANGUAGE plpgsql
    AS $$
declare v_c text; v_s int; n_yeni int := 0; n_deg int := 0;
begin
  select h.content, h.status_code into v_c, v_s from vix_istek q join net._http_response h on h.id = q.req and h.created >= q.at - interval '2 minutes' where q.id = 1 and q.durum = 'gonderildi';
  if v_s is null then return jsonb_build_object('durum','yanıt yok'); end if;
  if v_s <> 200 or left(v_c,1) <> '[' then update vix_istek set durum = 'hata' where id = 1; return jsonb_build_object('durum','hata','http',v_s); end if;
  with e as (select (x->>'date')::date d, (x->>'close')::numeric c from jsonb_array_elements(v_c::jsonb) x where (x->>'close') is not null),
       eski as (select e.d, m.value from e left join macro_series m on m.series_code = 'VIXCLS' and m.date = e.d),
       up as (insert into macro_series(series_code, date, value) select 'VIXCLS', d, c from e
              on conflict (series_code, date) do update set value = excluded.value where macro_series.value is distinct from excluded.value
              returning date)
  select count(*) filter (where eski.value is null), count(*) filter (where eski.value is not null) into n_yeni, n_deg
  from up join eski on eski.d = up.date;
  update vix_istek set durum = 'bitti' where id = 1;
  if n_deg > 0 then
    insert into veri_log(at, kapsam, code, sorun, kanit, islem, gerekce, durum)
    values (now(), 'makro', 'VIXCLS', 'VIX geçmiş kapanış değişti (EODHD)', jsonb_build_object('degisen', n_deg), 'macro_series güncellendi', 'gece işi', 'kontrol');
  end if;
  return jsonb_build_object('durum','ok','yeni',n_yeni,'degisen',n_deg);
end $$;


--
-- Name: vix_fire(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.vix_fire() RETURNS bigint
    LANGUAGE plpgsql
    AS $$
declare v_id bigint;
begin
  v_id := net.http_get('https://eodhd.com/api/eod/VIX.INDX?from='||(current_date - 10)||'&fmt=json&api_token='||(select value from runner_settings where key='eodhd_api_key'), timeout_milliseconds := 60000);
  insert into vix_istek(id, req, at, durum) values (1, v_id, now(), 'gonderildi')
  on conflict (id) do update set req = excluded.req, at = excluded.at, durum = 'gonderildi';
  return v_id;
end $$;


--
-- Name: wk_build(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.wk_build() RETURNS integer
    LANGUAGE plpgsql
    SET statement_timeout TO '0'
    AS $$
declare r record;
begin
 for r in select we from wk_we order by we loop
   insert into wk_mem select r.we, permaticker from sh_sp_members(r.we) on conflict do nothing;
 end loop;
 insert into wk_px
 select s.permaticker, date_trunc('week', s.date)::date, (array_agg(s.closeadj order by s.date desc))[1]
 from sh_sep s where s.permaticker in (select distinct permaticker from wk_mem) and s.date>='2003-08-18' and s.date<='2026-11-08'
 group by 1,2 on conflict do nothing;
 insert into runner_settings(key,value) values ('wk_build_done', now()::text) on conflict (key) do update set value=excluded.value;
 return 1;
end $$;


--
-- Name: wk_tear(text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.wk_tear(p_side text) RETURNS jsonb
    LANGUAGE sql
    AS $$
with m as (select to_char(rw+4,'YYYY-MM') x, exp(sum(ln(1+s))) gs, exp(sum(ln(1+b))) gb from wk_m where side=p_side group by 1),
q as (select x, exp(sum(ln(gs)) over (order by x)) eq, exp(sum(ln(gb)) over (order by x)) beq from m),
d as (select *, eq/max(eq) over (order by x)-1 dd, beq/max(beq) over (order by x)-1 bdd from q)
select jsonb_build_object('x', jsonb_agg(x order by x), 'eq', jsonb_agg(round(eq::numeric,4) order by x), 'beq', jsonb_agg(round(beq::numeric,4) order by x),
 'dd', jsonb_agg(round(dd::numeric,4) order by x), 'bdd', jsonb_agg(round(bdd::numeric,4) order by x)) from d $$;


--
-- Name: yonetim_sil(regclass, text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.yonetim_sil(p_tablo regclass, p_kosul text) RETURNS integer
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $$
declare
  n int;
  k text := lower(regexp_replace(coalesce(p_kosul, ''), '[\s();]+', '', 'g'));
begin
  if k = '' or k in ('true', '1=1') then
    raise exception 'yonetim_sil: koşul zorunlu (boş, true veya 1=1 olamaz)';
  end if;
  execute format('delete from %s where %s', p_tablo, p_kosul);
  get diagnostics n = row_count;
  return n;
end
$$;


--
-- Name: FUNCTION yonetim_sil(p_tablo regclass, p_kosul text); Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON FUNCTION public.yonetim_sil(p_tablo regclass, p_kosul text) IS 'Yönetici silme yardımcısı: koşullu satır siler, silinen satır sayısını döner. Koşul zorunlu.';


--
-- Name: yr_tab(text[]); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.yr_tab(keys text[]) RETURNS TABLE(k text, yr integer, ret double precision)
    LANGUAGE sql
    AS $$
 with a as (select k, d, eq from orb_eq where k = any(keys) union all select k,d,eq from t150_all where k = any(keys) and d>='2013-07-01'),
 y as (select k, extract(year from d)::int yr, (array_agg(eq order by d desc))[1] e1, (array_agg(eq order by d))[1] e0 from a group by 1,2)
 select k, yr, case when lag(e1) over (partition by k order by yr) is null then e1/e0-1 else e1/lag(e1) over (partition by k order by yr)-1 end from y $$;


--
-- Name: zero_clean(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.zero_clean() RETURNS void
    LANGUAGE plpgsql
    AS $$
begin
  create table if not exists bars_zero_bak_20261112 as select b.* from daily_bars b where b.close<=0 and b.symbol_id in (select distinct symbol_id from universe_ms2);
  delete from daily_bars b using bars_zero_bak_20261112 z where b.symbol_id=z.symbol_id and b.date=z.date;
  insert into fix_q(symbol_id) select distinct symbol_id from bars_zero_bak_20261112 on conflict (symbol_id) do update set done=false;
  perform cron.unschedule('zero-clean');
end $$;


SET default_tablespace = '';

SET default_table_access_method = heap;

--
-- Name: abd_faiz_istek; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.abd_faiz_istek (
    id integer NOT NULL,
    kaynak text NOT NULL,
    url text NOT NULL,
    req bigint,
    at timestamp with time zone,
    durum text DEFAULT 'bekliyor'::text NOT NULL,
    satir integer,
    fark integer,
    hata text,
    olusturuldu timestamp with time zone DEFAULT now() NOT NULL
);


--
-- Name: abd_faiz_istek_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.abd_faiz_istek_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: abd_faiz_istek_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.abd_faiz_istek_id_seq OWNED BY public.abd_faiz_istek.id;


--
-- Name: av19_cand_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.av19_cand_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: av_raw_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.av_raw_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: bilanco_takvim; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.bilanco_takvim (
    kod text NOT NULL,
    donem date NOT NULL,
    permaticker bigint,
    report_date date,
    before_after_market text,
    currency text,
    actual numeric,
    estimate numeric,
    difference numeric,
    percent numeric,
    ilk_alindi timestamp with time zone DEFAULT now() NOT NULL,
    guncellendi timestamp with time zone DEFAULT now() NOT NULL,
    kaynak text
);


--
-- Name: TABLE bilanco_takvim; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON TABLE public.bilanco_takvim IS 'EODHD earnings calendar (calendar/earnings). kod = EODHD kodu, donem = mali dönem sonu (EODHD date). permaticker: sh_tickers2 eşlemesi + fiyat ömrü filtresi. 3 Aralık 2026.';


--
-- Name: COLUMN bilanco_takvim.kaynak; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN public.bilanco_takvim.kaynak IS 'EODHD (10 Aralık 2026''ya kadar; null = EODHD) | AV (Alpha Vantage, 11 Aralık 2026''dan itibaren)';


--
-- Name: bilanco_takvim_av_istek; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.bilanco_takvim_av_istek (
    id bigint NOT NULL,
    tur text NOT NULL,
    kod text,
    permaticker bigint,
    sym text,
    req bigint,
    at timestamp with time zone,
    durum text DEFAULT 'bekliyor'::text,
    deneme integer DEFAULT 0,
    satir integer,
    hata text,
    olusturuldu timestamp with time zone DEFAULT now()
);


--
-- Name: bilanco_takvim_av_istek_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.bilanco_takvim_av_istek_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: bilanco_takvim_av_istek_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.bilanco_takvim_av_istek_id_seq OWNED BY public.bilanco_takvim_av_istek.id;


--
-- Name: bilanco_takvim_istek; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.bilanco_takvim_istek (
    id integer NOT NULL,
    kodlar text,
    bas date NOT NULL,
    "bit" date NOT NULL,
    durum text DEFAULT 'bekliyor'::text NOT NULL,
    req bigint,
    at timestamp with time zone,
    satir integer,
    deneme integer DEFAULT 0 NOT NULL,
    hata text
);


--
-- Name: bilanco_takvim_istek_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.bilanco_takvim_istek_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: bilanco_takvim_istek_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.bilanco_takvim_istek_id_seq OWNED BY public.bilanco_takvim_istek.id;


--
-- Name: bist_bilanco_ham; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.bist_bilanco_ham (
    symbol_id bigint,
    donem date,
    rapor date,
    zaman text,
    eps text
);


--
-- Name: bist_fund; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.bist_fund (
    symbol_id bigint NOT NULL,
    ticker text,
    durum text DEFAULT 'bekliyor'::text,
    req_id bigint,
    fired_at timestamp with time zone,
    hata text,
    fund jsonb,
    alindi timestamp with time zone
);


--
-- Name: bist_mali; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.bist_mali (
    symbol_id bigint NOT NULL,
    donem date NOT NULL,
    tur text NOT NULL,
    tablo text,
    kalem text NOT NULL,
    eodhd_alan text,
    deger numeric,
    para_birimi text,
    filing_date date,
    filing_kaynak text,
    para_karisik boolean,
    donem_2023_sonrasi boolean
);


--
-- Name: TABLE bist_mali; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON TABLE public.bist_mali IS 'BIST mali tablolar, EODHD fundamentals (olduğu gibi; oran yok). tur ceyrek/yil; filing_date yalnız bist_bilanco_ham.rapor (EODHD takvim) varsa; para_karisik: hissede birden fazla para birimi (TRL hariç); donem_2023_sonrasi: enflasyon muhasebesi dönemi işareti. tradelab #57.';


--
-- Name: bist_mali_ham; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.bist_mali_ham (
    symbol_id bigint NOT NULL,
    ticker text,
    durum text DEFAULT 'bekliyor'::text,
    req_id bigint,
    fired_at timestamp with time zone,
    hata text,
    ham jsonb,
    alindi timestamp with time zone
);


--
-- Name: TABLE bist_mali_ham; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON TABLE public.bist_mali_ham IS 'BIST EODHD fundamentals ham yanıt (Financials::Balance_Sheet, Income_Statement, Cash_Flow; quarterly+yearly), tradelab #57. Tek seferlik.';


--
-- Name: bist_mali_kalem; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.bist_mali_kalem (
    kalem text NOT NULL,
    tablo text,
    eodhd_alan text,
    sira integer
);


--
-- Name: bist_qa_dolgu; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.bist_qa_dolgu (
    code text,
    symbol_id bigint,
    bas date,
    "bit" date,
    gun bigint
);


--
-- Name: bist_qa_yahoo; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.bist_qa_yahoo (
    ysym text NOT NULL,
    req_id bigint,
    veri jsonb
);


--
-- Name: bist_sektor; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.bist_sektor (
    symbol_id bigint NOT NULL,
    code text,
    sektor text,
    endustri text,
    kaynak text,
    kaynak_tarih timestamp with time zone,
    borsadan_cikmis boolean
);


--
-- Name: TABLE bist_sektor; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON TABLE public.bist_sektor IS 'bist_mali''deki 683 BIST hissesi için sektör/endüstri. Kaynak: EODHD fundamentals GICS (General.GicSector/GicIndustry), sirket_bilgi''den kopya; İngilizce GICS adları, KAP sınıflaması değil. Sınıflama bugünkü haline aittir (tarihsel değil). Boş satırlar: EODHD''de sektörü olmayanlar (çoğu borsadan çıkmış). 2026-12-23.';


--
-- Name: bist_skylp_tv; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.bist_skylp_tv (
    date date NOT NULL,
    o numeric,
    h numeric,
    l numeric,
    c numeric,
    v bigint
);


--
-- Name: call_transcript; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.call_transcript (
    eid bigint NOT NULL,
    permaticker bigint,
    sorgu_ticker text,
    d0d date,
    av_ceyrek text NOT NULL,
    paragraf_no integer NOT NULL,
    konusmaci text,
    unvan text,
    metin text,
    sentiment numeric,
    cekildi timestamp with time zone DEFAULT now()
);


--
-- Name: TABLE call_transcript; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON TABLE public.call_transcript IS 'Bilanço görüşmesi metinleri (Alpha Vantage EARNINGS_CALL_TRANSCRIPT), olay (eid) başına; şirket adı + dönem (kazanc_bulten ile) doğrulandı. 14 Aralık 2026.';


--
-- Name: call_transcript_bos; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.call_transcript_bos (
    eid bigint NOT NULL,
    denenen jsonb,
    cevap text,
    guncellendi timestamp with time zone DEFAULT now()
);


--
-- Name: call_transcript_istek; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.call_transcript_istek (
    eid bigint NOT NULL,
    permaticker bigint,
    ticker text,
    d0d date,
    adaylar text[],
    ceyrek_adaylari text[],
    aday_i integer DEFAULT 1 NOT NULL,
    ceyrek_i integer DEFAULT 1 NOT NULL,
    durum text DEFAULT 'bekliyor'::text NOT NULL,
    bulunan_ticker text,
    bulunan_ceyrek text,
    denenen jsonb DEFAULT '[]'::jsonb NOT NULL,
    req bigint,
    at timestamp with time zone,
    deneme integer DEFAULT 0 NOT NULL,
    hata text
);


--
-- Name: catalog_events_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.catalog_events_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: catalog_setups_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.catalog_setups_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: corp_divs; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.corp_divs (
    symbol_id bigint NOT NULL,
    date date NOT NULL,
    value double precision,
    adj_value double precision,
    currency text,
    pay_date date,
    ignored boolean DEFAULT false
);


--
-- Name: corp_fix; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.corp_fix (
    symbol_id bigint NOT NULL,
    date date NOT NULL,
    factor double precision,
    kaynak text,
    log_id bigint
);


--
-- Name: TABLE corp_fix; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON TABLE public.corp_fix IS 'Elle doğrulanmış düzeltme katsayıları (adj_compute uygular). O günün getirisi (1+r)*factor olur. Ayrıntı veri_log.';


--
-- Name: corp_split_fix; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.corp_split_fix (
    symbol_id bigint NOT NULL,
    date date NOT NULL,
    eodhd_date date,
    factor double precision,
    ratio text,
    kaynak text,
    note text,
    created_at timestamp with time zone DEFAULT now()
);


--
-- Name: corp_splits; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.corp_splits (
    symbol_id bigint NOT NULL,
    date date NOT NULL,
    ratio text,
    factor double precision,
    kind text,
    in_price boolean,
    vol_raw boolean,
    vol_raw_sabit boolean,
    in_price_sabit boolean
);


--
-- Name: COLUMN corp_splits.vol_raw_sabit; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN public.corp_splits.vol_raw_sabit IS 'Elle/sağlamayla sabitlenen vol_raw (null = splits_verify hesaplar). 2026-12-18 nominal hacim sürekliliği testi (veri_log).';


--
-- Name: COLUMN corp_splits.in_price_sabit; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN public.corp_splits.in_price_sabit IS 'Elle/ikinci kaynakla sabitlenen in_price (null = splits_verify hesaplar). 2026-12-18 TradingView sağlaması (veri_log).';


--
-- Name: daily_bars; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.daily_bars (
    symbol_id bigint NOT NULL,
    date date NOT NULL,
    open double precision,
    high double precision,
    low double precision,
    close double precision,
    adj_close double precision,
    volume bigint,
    split_factor double precision,
    adj_factor double precision,
    vol_factor double precision
);


--
-- Name: data_loads_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.data_loads_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: dq_flags_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.dq_flags_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: ds_8k_ek; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.ds_8k_ek (
    acc text NOT NULL,
    cik bigint,
    permaticker bigint,
    form text,
    dosya_gunu date,
    kabul timestamp with time zone,
    maddeler text
);


--
-- Name: TABLE ds_8k_ek; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON TABLE public.ds_8k_ek IS 'tradelab #58: SEC submissions''dan 8-K madde 2.02 kayıtları (2024-06 sonrası), ds evreni (us_univ 2024+) için; kazanc_8k''yi tamamlar.';


--
-- Name: ds_bilanco; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.ds_bilanco (
    permaticker bigint NOT NULL,
    e date NOT NULL,
    kaynak text NOT NULL
);


--
-- Name: TABLE ds_bilanco; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON TABLE public.ds_bilanco IS 'tradelab #58: bilanço tepki günü. 8k = SEC 8-K madde 2.02 (16:00 ET sonrası → ertesi işlem günü); eodhd = yaklaşan takvim.';


--
-- Name: ds_calisma; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.ds_calisma (
    gun date NOT NULL,
    basla timestamp with time zone,
    tarama_bitti timestamp with time zone,
    sonuc jsonb
);


--
-- Name: ds_grup; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.ds_grup (
    tier text NOT NULL,
    d date NOT NULL,
    r double precision,
    n integer
);


--
-- Name: TABLE ds_grup; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON TABLE public.ds_grup IS 'tradelab #58: tier eşit ağırlıklı günlük getiri (us_univ, rank_date sonrası geçerli yıl).';


--
-- Name: ds_ham; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.ds_ham (
    permaticker bigint NOT NULL,
    d date NOT NULL,
    o double precision,
    h double precision,
    l double precision,
    c double precision,
    pc double precision,
    atr double precision,
    rvol double precision,
    seviye double precision,
    n_dip integer,
    dipler date[],
    ma200 double precision,
    ma200p double precision,
    cr20 double precision,
    x10 date,
    tekrar boolean,
    c11 double precision,
    ndown integer,
    hi252 double precision,
    lo252 double precision,
    hesap timestamp with time zone DEFAULT now()
);


--
-- Name: TABLE ds_ham; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON TABLE public.ds_ham IS 'Destek Shakeout ara tablo (tradelab #58): destek + sinyal şart 1-3 geçen günler (2026+), ds_gece doldurur.';


--
-- Name: us_univ; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.us_univ (
    year integer NOT NULL,
    rank_date date,
    permaticker bigint NOT NULL,
    ticker text,
    cik bigint,
    close double precision,
    mcap double precision,
    adv double precision,
    tier text,
    rk integer,
    cikis date
);


--
-- Name: ds_hesap; Type: VIEW; Schema: public; Owner: -
--

CREATE VIEW public.ds_hesap AS
 WITH yil AS (
         SELECT z.year,
            z.rank_date,
            lead(z.rank_date) OVER (ORDER BY z.year) AS "bit"
           FROM ( SELECT DISTINCT us_univ.year,
                    us_univ.rank_date
                   FROM public.us_univ) z
        ), h AS (
         SELECT h.permaticker,
            h.d,
            h.o,
            h.h,
            h.l,
            h.c,
            h.pc,
            h.atr,
            h.rvol,
            h.seviye,
            h.n_dip,
            h.dipler,
            h.ma200,
            h.ma200p,
            h.cr20,
            h.x10,
            h.tekrar,
            h.c11,
            h.ndown,
            h.hi252,
            h.lo252,
            h.hesap,
            u.tier AS grp
           FROM ((public.ds_ham h
             JOIN public.us_univ u ON (((u.permaticker = h.permaticker) AND (u.tier = ANY (ARRAY['mid'::text, 'small'::text, 'micro'::text])))))
             JOIN yil y ON (((y.year = u.year) AND (h.d > y.rank_date) AND (h.d <= COALESCE(y."bit", '9999-12-31'::date)) AND ((u.cikis IS NULL) OR (h.d < u.cikis)))))
        ), f AS (
         SELECT h.permaticker,
            h.d,
            h.o,
            h.h,
            h.l,
            h.c,
            h.pc,
            h.atr,
            h.rvol,
            h.seviye,
            h.n_dip,
            h.dipler,
            h.ma200,
            h.ma200p,
            h.cr20,
            h.x10,
            h.tekrar,
            h.c11,
            h.ndown,
            h.hi252,
            h.lo252,
            h.hesap,
            h.grp,
            (EXISTS ( SELECT 1
                   FROM public.ds_bilanco b
                  WHERE ((b.permaticker = h.permaticker) AND ((b.e >= (h.d - 3)) AND (b.e <= COALESCE(h.x10, (h.d + 14))))))) AS bil,
            (EXISTS ( SELECT 1
                   FROM public.ds_bilanco b
                  WHERE ((b.permaticker = h.permaticker) AND ((b.e >= (h.d - 200)) AND (b.e <= (h.d + 200)))))) AS bil_veri,
            ((COALESCE(h.x10, (h.d + 14)) >= CURRENT_DATE) AND (NOT (EXISTS ( SELECT 1
                   FROM public.ds_bilanco b
                  WHERE ((b.permaticker = h.permaticker) AND (b.kaynak = 'eodhd'::text) AND (b.e >= CURRENT_DATE)))))) AS belirsiz,
            COALESCE((( SELECT g.r
                   FROM public.ds_grup g
                  WHERE ((g.tier = h.grp) AND (g.d = h.d))) < ('-0.015'::numeric)::double precision), false) AS endeks,
            ((((h.c11 - h.pc) / h.atr) >= (1)::double precision) AND (h.ndown >= 8)) AS gradual,
            (( SELECT max(q.g) AS max
                   FROM ( SELECT (lead(x.x, 1, h.d) OVER (ORDER BY x.x) - x.x) AS g
                           FROM unnest(h.dipler) x(x)) q) < 60) AS pespese,
            ((h.atr / h.pc) >= (0.03)::double precision) AS atr3,
            (h.rvol >= (5)::double precision) AS hacim5,
            ((h.c > h.seviye) OR (((h.c - h.l) / NULLIF((h.h - h.l), (0)::double precision)) >= ((2.0 / (3)::numeric))::double precision)) AS toparlama,
            (((h.pc - h.lo252) / NULLIF((h.hi252 - h.lo252), (0)::double precision)) >= (0.6)::double precision) AS ust52,
            ((NOT h.tekrar) AND (COALESCE(h.cr20, (0)::double precision) >= (0.02)::double precision) AND (h.ma200 > h.ma200p) AND (h.c < h.pc) AND ((h.atr / h.pc) <= (0.06)::double precision) AND (((h.o - h.pc) / h.atr) >= ('-1'::integer)::double precision) AND (((h.pc - h.l) / h.atr) <= (4)::double precision) AND (((h.l / h.pc) - (1)::double precision) >= ('-0.15'::numeric)::double precision)) AS kural
           FROM h
        )
 SELECT permaticker,
    d,
    o,
    h,
    l,
    c,
    pc,
    atr,
    rvol,
    seviye,
    n_dip,
    dipler,
    ma200,
    ma200p,
    cr20,
    x10,
    tekrar,
    c11,
    ndown,
    hi252,
    lo252,
    hesap,
    grp,
    bil,
    bil_veri,
    belirsiz,
    endeks,
    gradual,
    pespese,
    atr3,
    hacim5,
    toparlama,
    ust52,
    kural,
    (endeks OR gradual) AS elendi,
        CASE
            WHEN (endeks OR gradual) THEN NULL::integer
            ELSE (((((pespese)::integer + (atr3)::integer) + (hacim5)::integer) + (COALESCE(toparlama, false))::integer) + (COALESCE(ust52, false))::integer)
        END AS puan
   FROM f;


--
-- Name: ds_istek; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.ds_istek (
    id integer NOT NULL,
    tur text,
    req bigint,
    at timestamp with time zone DEFAULT now(),
    durum text DEFAULT 'gonderildi'::text,
    satir integer,
    hata text
);


--
-- Name: ds_istek_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.ds_istek_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: ds_istek_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.ds_istek_id_seq OWNED BY public.ds_istek.id;


--
-- Name: ds_kuyruk; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.ds_kuyruk (
    permaticker bigint NOT NULL,
    tur text,
    bitti date
);


--
-- Name: ds_sec_istek; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.ds_sec_istek (
    cik bigint NOT NULL,
    permaticker bigint,
    req bigint,
    at timestamp with time zone,
    durum text DEFAULT 'bekliyor'::text,
    hata text
);


--
-- Name: ds_sinyal; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.ds_sinyal (
    permaticker bigint NOT NULL,
    gun date NOT NULL,
    ticker text,
    sirket text,
    sektor text,
    grup text,
    seviye double precision,
    giris double precision,
    puan integer,
    elendi boolean,
    pespese boolean,
    atr3 boolean,
    hacim5 boolean,
    toparlama boolean,
    ust52 boolean,
    endeks boolean,
    gradual boolean,
    bilanco_belirsiz boolean,
    bilanco_10gun boolean DEFAULT false,
    geri_alma_gun integer,
    getiri double precision,
    son_fiyat_gunu date,
    eklendi timestamp with time zone DEFAULT now(),
    guncellendi timestamp with time zone DEFAULT now()
);


--
-- Name: TABLE ds_sinyal; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON TABLE public.ds_sinyal IS 'Destek Shakeout sinyalleri, ABD mid/small/micro, 2025-01-01+ (tradelab #58, ATHunter #27). Gece ds_gece_p ile güncellenir; satır silinmez.';


--
-- Name: eodhd_ipo; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.eodhd_ipo (
    code text NOT NULL,
    exchange text,
    name text,
    currency text,
    start_date date,
    filing_date date,
    amended_date date,
    price_from numeric,
    price_to numeric,
    offer_price numeric,
    shares numeric,
    deal_type text,
    alindi timestamp with time zone DEFAULT now()
);


--
-- Name: TABLE eodhd_ipo; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON TABLE public.eodhd_ipo IS 'EODHD IPO takvimi (ABD + İstanbul kayıtları), ham kaynak. 23 Kasım 2026.';


--
-- Name: eodhd_list_blob_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.eodhd_list_blob_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: eps_hist; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.eps_hist (
    symbol_id bigint NOT NULL,
    period date NOT NULL,
    report_date date,
    timing text,
    eps_actual double precision,
    eps_estimate double precision,
    surprise_pct double precision
);


--
-- Name: eu_aday; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.eu_aday (
    ticker text NOT NULL,
    borsa text NOT NULL,
    kod text NOT NULL,
    ad text,
    isin text,
    para text,
    durum_liste text NOT NULL,
    ad_fon_benzeri boolean,
    req_id bigint,
    fired_at timestamp with time zone,
    durum text DEFAULT 'bekliyor'::text NOT NULL,
    hata text,
    fund jsonb,
    alindi timestamp with time zone,
    karar text,
    neden text
);


--
-- Name: TABLE eu_aday; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON TABLE public.eu_aday IS 'Avrupa hisse evreni adayları ve EODHD fundamentals ham yanıtı (kart tradelab#56). Geçici çalışma tablosu.';


--
-- Name: eu_bilanco; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.eu_bilanco (
    symbol_id bigint NOT NULL,
    tarih date NOT NULL,
    donem date,
    zaman text,
    kaynak text DEFAULT 'EODHD Earnings::History'::text
);


--
-- Name: TABLE eu_bilanco; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON TABLE public.eu_bilanco IS 'Avrupa/UK hisseleri geçmiş bilanço açıklama tarihleri (EODHD fundamentals Earnings::History.reportDate). Açıklama tarihi dönem sonuyla aynı ya da dönemden önce olan kayıtlar alınmadı. tradelab#56';


--
-- Name: eu_buyukluk; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.eu_buyukluk (
    yil integer NOT NULL,
    symbol_id bigint NOT NULL,
    tarih date,
    kapanis double precision,
    para text,
    kapanis_usd double precision,
    pay double precision,
    pay_tarihi date,
    piyasa_degeri_usd double precision,
    nom_hacim20_usd double precision,
    evren boolean
);


--
-- Name: TABLE eu_buyukluk; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON TABLE public.eu_buyukluk IS 'Avrupa/UK hisseleri: her yıl mayıs sonu (31 Mayıs ve öncesindeki son işlem günü, en çok 10 gün önce) ham kapanış, o tarihteki pay sayısı (EODHD outstandingShares çeyreklik, son 18 ay; EODHD çoğu hissede sonraki bölünmelere göre düzelttiği için eu_pay_carpan ile o günün pay sayısına çevrildi; çarpan güvenilmezse boş), piyasa değeri USD (1 trilyon $ üstü boş), son 20 işlem günü ortalama nominal hacim USD. GBX /100. evren=false: hariç hisse. tradelab#56';


--
-- Name: eu_fetch; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.eu_fetch (
    symbol_id bigint NOT NULL,
    kind text NOT NULL,
    req_id bigint,
    fired_at timestamp with time zone,
    durum text DEFAULT 'bekliyor'::text NOT NULL,
    n integer,
    err text
);


--
-- Name: TABLE eu_fetch; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON TABLE public.eu_fetch IS 'Avrupa fiyat/split/temettü indirme kuyruğu (tradelab#56). Geçici.';


--
-- Name: eu_onar_log; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.eu_onar_log (
    symbol_id bigint,
    d1 date,
    d2 date,
    tur text,
    carpan double precision,
    at timestamp with time zone DEFAULT now()
);


--
-- Name: TABLE eu_onar_log; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON TABLE public.eu_onar_log IS 'tradelab#56: ×100 sıçrama onarımları (kisa_sicrama: aradaki barlar ölçeklendi; birim_degisimi: LSE pence/sterlin, önceki segment ölçeklendi; eksik_split: corp_fix eklendi).';


--
-- Name: eu_qa_endeks; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.eu_qa_endeks (
    kod text NOT NULL,
    date date NOT NULL,
    close double precision
);


--
-- Name: TABLE eu_qa_endeks; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON TABLE public.eu_qa_endeks IS 'tradelab#56 sağlama: resmi endeks kapanışları (EODHD INDX). Geçici.';


--
-- Name: eu_qa_endeks_kar; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.eu_qa_endeks_kar (
    kod text NOT NULL,
    date date NOT NULL,
    r_biz double precision,
    r_resmi double precision,
    n integer
);


--
-- Name: eu_qa_getiri; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.eu_qa_getiri (
    symbol_id bigint NOT NULL,
    yil integer NOT NULL,
    getiri double precision,
    nom_med double precision
);


--
-- Name: eu_qa_gun; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.eu_qa_gun (
    exchange text NOT NULL,
    date date NOT NULL,
    n integer,
    n_sifir integer
);


--
-- Name: TABLE eu_qa_gun; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON TABLE public.eu_qa_gun IS 'tradelab#56 QA: borsa × gün bar sayısı ve sıfır hacimli bar sayısı (tatil sahte barı taraması). Geçici.';


--
-- Name: eu_qa_hacim; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.eu_qa_hacim (
    exchange text NOT NULL,
    yil integer NOT NULL,
    para text,
    nom_yerel numeric,
    nom_usd numeric,
    hisse integer
);


--
-- Name: eu_qa_hacim_resmi; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.eu_qa_hacim_resmi (
    ulke text NOT NULL,
    yil integer NOT NULL,
    deger_usd numeric,
    kaynak text
);


--
-- Name: eu_qa_hacim_sym; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.eu_qa_hacim_sym (
    symbol_id bigint NOT NULL,
    exchange text,
    yil integer NOT NULL,
    para text,
    nom_yerel numeric,
    gun integer
);


--
-- Name: eu_qa_likit; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.eu_qa_likit (
    symbol_id bigint NOT NULL,
    date date NOT NULL,
    oran double precision,
    nom_usd double precision,
    geri boolean,
    spl boolean
);


--
-- Name: eu_qa_nom_sicrama; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.eu_qa_nom_sicrama (
    symbol_id bigint NOT NULL,
    date date NOT NULL,
    kind text,
    factor numeric,
    nom_once numeric,
    nom_sonra numeric
);


--
-- Name: eu_qa_sicrama; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.eu_qa_sicrama (
    symbol_id bigint,
    date date,
    pc double precision,
    c double precision,
    oran double precision,
    tur text
);


--
-- Name: TABLE eu_qa_sicrama; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON TABLE public.eu_qa_sicrama IS 'tradelab#56 QA: ham kapanışta günlük büyük sıçramalar (birim/bölünme taraması). Geçici.';


--
-- Name: eu_qa_sinif; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.eu_qa_sinif (
    a bigint NOT NULL,
    b bigint NOT NULL,
    n integer,
    kor double precision,
    nom_a double precision,
    nom_b double precision
);


--
-- Name: TABLE eu_qa_sinif; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON TABLE public.eu_qa_sinif IS 'tradelab#56: aynı borsa + aynı ilk ad kelimesi olan hisse çiftleri; ortak son 250 günde getiri korelasyonu ve medyan nominal hacim (pay sınıfı/ikinci hat tekrarı taraması). Geçici.';


--
-- Name: eu_qa_spin_test; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.eu_qa_spin_test (
    symbol_id bigint,
    date date,
    factor double precision,
    vol_raw boolean,
    nom_once double precision,
    nom_sonra double precision
);


--
-- Name: eu_qa_split_karsi; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.eu_qa_split_karsi (
    symbol_id bigint,
    y_tarih date,
    y_oran numeric,
    b_tarih date,
    b_oran double precision,
    kind text,
    in_price boolean
);


--
-- Name: eu_qa_split_yahoo; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.eu_qa_split_yahoo (
    symbol_id bigint NOT NULL,
    code text,
    exchange text,
    ysym text,
    grup text,
    req_id bigint,
    splits jsonb,
    durum text
);


--
-- Name: eu_qa_tick; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.eu_qa_tick (
    symbol_id bigint,
    d1 date,
    d2 date
);


--
-- Name: eu_qa_yahoo; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.eu_qa_yahoo (
    symbol_id bigint NOT NULL,
    date date NOT NULL,
    ysym text,
    req_id bigint,
    y_close double precision,
    biz double precision,
    durum text
);


--
-- Name: eu_qa_yil; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.eu_qa_yil (
    exchange text NOT NULL,
    yil integer NOT NULL,
    hisse integer,
    satir bigint
);


--
-- Name: eu_split_duzelt; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.eu_split_duzelt (
    symbol_id bigint,
    date date,
    factor numeric,
    vol_raw boolean,
    in_price boolean,
    code text,
    exchange text
);


--
-- Name: eu_split_duzelt_once; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.eu_split_duzelt_once (
    symbol_id bigint,
    date date,
    adj_factor double precision,
    split_factor double precision,
    vol_factor double precision
);


--
-- Name: eu_volraw_duzelt; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.eu_volraw_duzelt (
    symbol_id bigint,
    date date,
    eski boolean,
    yeni boolean
);


--
-- Name: eu_yer_tutucu_sil; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.eu_yer_tutucu_sil (
    symbol_id bigint,
    date date,
    close double precision,
    volume bigint
);


--
-- Name: evds_istek; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.evds_istek (
    series_code text NOT NULL,
    req bigint,
    at timestamp with time zone,
    durum text,
    n integer,
    bas date NOT NULL
);


--
-- Name: TABLE evds_istek; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON TABLE public.evds_istek IS 'EVDS istek kuyruğu (pg_net). Seriler macro_series_info.source like ''%EVDS%''.';


--
-- Name: events_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.events_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: events; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.events (
    id bigint DEFAULT nextval('public.events_id_seq'::regclass) NOT NULL,
    symbol_id bigint NOT NULL,
    event_type text NOT NULL,
    event_date date NOT NULL,
    event_time text DEFAULT 'bilinmiyor'::text NOT NULL,
    reaction_date date,
    data jsonb DEFAULT '{}'::jsonb NOT NULL,
    source text,
    CONSTRAINT events_event_time_check CHECK ((event_time = ANY (ARRAY['seans öncesi'::text, 'seans içi'::text, 'kapanış sonrası'::text, 'bilinmiyor'::text]))),
    CONSTRAINT events_event_type_check CHECK ((event_type = ANY (ARRAY['bilanço'::text, 'halka arz'::text, 'bölünme'::text, 'temettü'::text, 'diğer'::text])))
);


--
-- Name: fh_raw_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.fh_raw_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: fiyat_ek_istek; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.fiyat_ek_istek (
    symbol_id bigint NOT NULL,
    code text NOT NULL,
    exchange text NOT NULL,
    req bigint,
    at timestamp with time zone,
    durum text,
    yeni integer,
    hata text
);


--
-- Name: fund_snapshot; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.fund_snapshot (
    symbol_id bigint NOT NULL,
    mcap_base numeric,
    mcap_base_date date,
    shares_now numeric,
    sector text,
    industry text,
    gic_sector text,
    gic_industry text,
    is_delisted boolean,
    delisted_date date,
    updated_at date,
    loaded_at timestamp with time zone DEFAULT now(),
    cik text,
    isin text,
    cusip text,
    fiscal_year_end text,
    name text,
    sec_type text,
    country_iso text,
    home_category text,
    ipo_date date
);


--
-- Name: haber_er; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.haber_er (
    uri text NOT NULL,
    permaticker bigint NOT NULL,
    code text,
    yayin_utc timestamp with time zone,
    kaynak text,
    baslik text,
    url text,
    tur text,
    dil text,
    olay_kimlik text,
    tekrar boolean,
    alaka integer,
    duygu numeric,
    sorgu_id bigint
);


--
-- Name: TABLE haber_er; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON TABLE public.haber_er IS 'newsapi.ai (Event Registry) şirket haberleri (başlıkta şirket adı). Kaynak: getArticles, lang=eng, dataType news+pr. 13 Aralık 2026.';


--
-- Name: haber_er_sorgu; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.haber_er_sorgu (
    id bigint NOT NULL,
    permaticker bigint,
    code text,
    kw text NOT NULL,
    d1 date NOT NULL,
    d2 date NOT NULL,
    toplam integer,
    gelen integer,
    token integer,
    durum text DEFAULT 'bekliyor'::text NOT NULL,
    cekim_zamani timestamp with time zone,
    req bigint,
    at timestamp with time zone,
    deneme integer DEFAULT 0 NOT NULL,
    hata text
);


--
-- Name: TABLE haber_er_sorgu; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON TABLE public.haber_er_sorgu IS 'newsapi.ai (Event Registry) haber sorguları. Sıfır haber dönen sorgu da kayıtlı (toplam=0). token = req-tokens başlığı. 13 Aralık 2026.';


--
-- Name: haber_er_sorgu_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.haber_er_sorgu_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: haber_er_sorgu_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.haber_er_sorgu_id_seq OWNED BY public.haber_er_sorgu.id;


--
-- Name: insider_bos; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.insider_bos (
    eid bigint NOT NULL,
    denenen_tickerlar jsonb,
    cevap text
);


--
-- Name: insider_islem; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.insider_islem (
    eid bigint NOT NULL,
    permaticker bigint,
    sorgu_ticker text,
    islem_tarihi date,
    rapor_tarihi date,
    sahip_adi text,
    sahip_cik text,
    iliski text,
    unvan text,
    kod text,
    adet numeric,
    fiyat numeric,
    alis_satis text,
    islem_sonrasi_adet numeric,
    link text,
    cekildi timestamp with time zone DEFAULT now()
);


--
-- Name: insider_istek; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.insider_istek (
    eid bigint NOT NULL,
    permaticker bigint,
    ticker text,
    d0d date,
    adaylar text[],
    aday_i integer DEFAULT 1,
    durum text DEFAULT 'bekliyor'::text NOT NULL,
    req bigint,
    at timestamp with time zone,
    hata text,
    deneme integer DEFAULT 0,
    bulunan_ticker text,
    islem integer DEFAULT 0,
    sinir_dolu boolean DEFAULT false,
    yabanci integer DEFAULT 0
);


--
-- Name: intraday_event_labels_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.intraday_event_labels_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: intraday_events_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.intraday_events_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: intraday_jobs_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.intraday_jobs_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: intraday_rule_sets_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.intraday_rule_sets_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: ipo; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.ipo (
    pazar text NOT NULL,
    anahtar bigint NOT NULL,
    kod text,
    arz_kodu text,
    ad text,
    borsa text,
    sektor text,
    endustri text,
    arz_tarihi date,
    ilk_islem date,
    arz_fiyati numeric,
    arz_adet numeric,
    arz_tutari numeric,
    para text,
    arz_tutari_usd numeric,
    toplam_pay numeric,
    halka_aciklik numeric,
    ilk_acilis numeric,
    ilk_kapanis numeric,
    ilk_gun_getiri numeric,
    getiri_1a numeric,
    getiri_3a numeric,
    getiri_1y numeric,
    kaynak text,
    kaynak_id text,
    guncelleme timestamp with time zone DEFAULT now(),
    piyasa_degeri numeric,
    pd_tarihi date
);


--
-- Name: TABLE ipo; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON TABLE public.ipo IS 'Halka arzlar 2016+ (ABD: Nasdaq IPO takvimi + Sharadar; TR: KAP). Getiriler arz fiyatından, temettü+split düzeltmeli. 23 Kasım 2026.';


--
-- Name: COLUMN ipo.piyasa_degeri; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN public.ipo.piyasa_degeri IS 'Güncel piyasa değeri (US: USD, Sharadar daily; TR: TL, İş Yatırım PD) — haftalık';


--
-- Name: ipo_istek; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.ipo_istek (
    ay text NOT NULL,
    kaynak text,
    req bigint,
    at timestamp with time zone,
    durum text,
    veri jsonb
);


--
-- Name: TABLE ipo_istek; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON TABLE public.ipo_istek IS 'IPO kaynak istek kuyruğu (pg_net).';


--
-- Name: ipo_nasdaq; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.ipo_nasdaq (
    deal_id text NOT NULL,
    ticker text,
    company text,
    exchange text,
    price numeric,
    shares numeric,
    amount numeric,
    priced_date date,
    status text,
    ay text,
    alindi timestamp with time zone DEFAULT now()
);


--
-- Name: TABLE ipo_nasdaq; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON TABLE public.ipo_nasdaq IS 'Nasdaq IPO takvimi (api.nasdaq.com/api/ipo/calendar, priced), tüm ABD borsaları, 2016+. Ham kaynak. 23 Kasım 2026.';


--
-- Name: jobs_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.jobs_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: kazanc_8k; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.kazanc_8k (
    acc text NOT NULL,
    cik bigint NOT NULL,
    permaticker bigint,
    form text NOT NULL,
    dosya_gunu date,
    kabul timestamp with time zone NOT NULL,
    maddeler text,
    eklendi timestamp with time zone DEFAULT now() NOT NULL
);


--
-- Name: TABLE kazanc_8k; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON TABLE public.kazanc_8k IS 'SEC 8-K/8-K-A madde 2.02 kayıtları (bilanço açıklaması, ön sonuç dahil). kabul = SEC kabul zamanı. Kaynak: data.sec.gov/submissions. ABD micro evreni; her gece yenilenir.';


--
-- Name: kazanc_bulten; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.kazanc_bulten (
    accession text NOT NULL,
    cik bigint,
    permaticker bigint,
    d0d date,
    belge_adi text,
    metin text,
    karakter integer,
    durum text,
    indirildi timestamp with time zone DEFAULT now()
);


--
-- Name: TABLE kazanc_bulten; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON TABLE public.kazanc_bulten IS 'PEAD olaylarının kazanç basın bültenleri (8-K madde 2.02, Exhibit 99.x), düz metin. Kaynak liste TradeLab kb_liste2. 23 Kasım 2026.';


--
-- Name: kazanc_bulten_8k; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.kazanc_bulten_8k (
    cik bigint NOT NULL,
    accession text NOT NULL,
    form text,
    kabul timestamp without time zone,
    maddeler text
);


--
-- Name: TABLE kazanc_bulten_8k; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON TABLE public.kazanc_bulten_8k IS 'EDGAR submissions''tan 8-K / 8-K/A listesi (accession eşleme için).';


--
-- Name: kazanc_bulten_istek; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.kazanc_bulten_istek (
    permaticker bigint NOT NULL,
    d0d date NOT NULL,
    cik bigint,
    et timestamp without time zone,
    accession text,
    asama integer DEFAULT 1,
    adim text,
    url text,
    belge_adi text,
    req bigint,
    at timestamp with time zone,
    durum text,
    deneme integer DEFAULT 0,
    hata text
);


--
-- Name: TABLE kazanc_bulten_istek; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON TABLE public.kazanc_bulten_istek IS 'kazanc_bulten indirme kuyruğu.';


--
-- Name: kazanc_bulten_sinif; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.kazanc_bulten_sinif (
    accession text NOT NULL,
    permaticker bigint,
    d0d date,
    guidance text,
    guidance_tur text,
    cumle text,
    kar_eden boolean,
    guncelleme timestamp with time zone DEFAULT now()
);


--
-- Name: kazanc_bulten_sub; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.kazanc_bulten_sub (
    cik bigint NOT NULL,
    sayfa text NOT NULL,
    req bigint,
    at timestamp with time zone,
    durum text,
    deneme integer DEFAULT 0
);


--
-- Name: kazanc_istek; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.kazanc_istek (
    cik bigint NOT NULL,
    permaticker bigint,
    req bigint,
    at timestamp with time zone,
    durum text,
    hata text
);


--
-- Name: ms_members; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.ms_members (
    year integer NOT NULL,
    symbol_id bigint NOT NULL,
    cluster text,
    mcap double precision,
    mcap_src text,
    nv12 double precision,
    sector text,
    kept boolean,
    crk integer
);


--
-- Name: sp500_periods; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.sp500_periods (
    rid integer,
    ticker text,
    code text,
    symbol_id integer,
    date_from date,
    date_to date,
    kural text
);


--
-- Name: symbols_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.symbols_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: symbols; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.symbols (
    id bigint DEFAULT nextval('public.symbols_id_seq'::regclass) NOT NULL,
    code text NOT NULL,
    exchange text NOT NULL,
    name text,
    market text,
    type text,
    currency text,
    sector text,
    industry text,
    is_delisted boolean DEFAULT false NOT NULL,
    first_date date,
    last_date date,
    extra jsonb DEFAULT '{}'::jsonb NOT NULL,
    CONSTRAINT symbols_exchange_check CHECK ((exchange = ANY (ARRAY['US'::text, 'IS'::text, 'FOREX'::text, 'COMM'::text, 'INDX'::text, 'LSE'::text, 'XETRA'::text, 'PA'::text, 'AS'::text, 'MI'::text, 'MC'::text, 'SW'::text, 'ST'::text]))),
    CONSTRAINT symbols_market_check CHECK ((market = ANY (ARRAY['ABD hisse'::text, 'BIST hisse'::text, 'FX'::text, 'Vadeli'::text, 'Endeks'::text, 'UK hisse'::text, 'Avrupa hisse'::text]))),
    CONSTRAINT symbols_type_check CHECK ((type = ANY (ARRAY['hisse'::text, 'ETF'::text, 'endeks'::text, 'döviz'::text, 'vadeli'::text])))
);


--
-- Name: keep_symbols; Type: VIEW; Schema: public; Owner: -
--

CREATE VIEW public.keep_symbols AS
 SELECT id,
        CASE
            WHEN (EXISTS ( SELECT 1
               FROM public.sp500_periods p
              WHERE (p.symbol_id = s.id))) THEN 'S&P 500'::text
            WHEN (EXISTS ( SELECT 1
               FROM public.ms_members m
              WHERE (m.symbol_id = s.id))) THEN 'US mid/small'::text
            WHEN (market = 'BIST hisse'::text) THEN 'BIST'::text
            WHEN (market = ANY (ARRAY['Endeks'::text, 'FX'::text])) THEN market
            WHEN (extra ? 'yardimci'::text) THEN 'yardımcı'::text
            WHEN ((extra ? 'spin_off'::text) AND (EXISTS ( SELECT 1
               FROM public.symbols d
              WHERE ((d.exchange = s.exchange) AND (d.code = ((s.extra -> 'spin_off'::text) ->> 'devam'::text)) AND ((EXISTS ( SELECT 1
                       FROM public.sp500_periods p
                      WHERE (p.symbol_id = d.id))) OR (EXISTS ( SELECT 1
                       FROM public.ms_members m
                      WHERE (m.symbol_id = d.id)))))))) THEN (('olay öncesi seri ('::text || ((extra -> 'spin_off'::text) ->> 'devam'::text)) || ')'::text)
            ELSE NULL::text
        END AS why
   FROM public.symbols s;


--
-- Name: lm_sozluk; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.lm_sozluk (
    kelime text NOT NULL,
    negative boolean,
    positive boolean,
    uncertainty boolean,
    litigious boolean,
    strong_modal boolean,
    weak_modal boolean,
    constraining boolean,
    surum text
);


--
-- Name: macro_series; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.macro_series (
    series_code text NOT NULL,
    date date NOT NULL,
    value real
);


--
-- Name: macro_series_info; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.macro_series_info (
    series_code text NOT NULL,
    name text,
    frequency text,
    unit text,
    source text
);


--
-- Name: mevduat_stopaj; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.mevduat_stopaj (
    baslangic date NOT NULL,
    bitis date,
    oran numeric NOT NULL,
    kaynak text NOT NULL
);


--
-- Name: TABLE mevduat_stopaj; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON TABLE public.mevduat_stopaj IS 'TL mevduat stopajı, 3 aya kadar vadeli (2006 sonrası "vadesiz ve 6 aya kadar" grubu). Oran = açılan/vadesi yenilenen hesaplar için yürürlük tarihi.';


--
-- Name: migration_archive_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.migration_archive_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: minute_bars; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.minute_bars (
    symbol_id bigint NOT NULL,
    ts timestamp with time zone NOT NULL,
    open real,
    high real,
    low real,
    close real,
    volume bigint
);


--
-- Name: ms_exclude; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.ms_exclude (
    symbol_id bigint NOT NULL,
    neden text,
    at timestamp with time zone DEFAULT now()
);


--
-- Name: ms_exclude_y; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.ms_exclude_y (
    year integer NOT NULL,
    symbol_id bigint NOT NULL,
    neden text
);


--
-- Name: ms_manual_excl; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.ms_manual_excl (
    code text NOT NULL,
    reason text
);


--
-- Name: ms_review; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.ms_review (
    tier text NOT NULL,
    symbol_id bigint NOT NULL,
    year integer NOT NULL,
    start_d date,
    end_d date,
    mcap numeric,
    adv numeric,
    yr_ret double precision,
    suspect text
);


--
-- Name: news_events_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.news_events_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: opsiyon_leaps; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.opsiyon_leaps (
    permaticker bigint NOT NULL,
    ticker text NOT NULL,
    tier text,
    opsiyon_var boolean,
    en_uzak_vade date,
    vade_sayisi integer,
    leaps_vade_sayisi integer,
    leaps_acik_pozisyon bigint,
    veri_tarihi date,
    kaynak_mesaj text,
    alindi timestamp with time zone DEFAULT now(),
    durum text
);


--
-- Name: TABLE opsiyon_leaps; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON TABLE public.opsiyon_leaps IS 'Small+micro evrende LEAPS taraması (kart tradelab#38). Kaynak Alpha Vantage HISTORICAL_OPTIONS (tarihsiz = son işlem günü, zincirin tamamı). LEAPS = vadesi veri_tarihi + 12 aydan uzak. leaps_acik_pozisyon = bu vadelerdeki call+put açık pozisyon toplamı.';


--
-- Name: COLUMN opsiyon_leaps.opsiyon_var; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN public.opsiyon_leaps.opsiyon_var IS 'true = zincir döndü; null = kaynakta veri yok (bilinmiyor)';


--
-- Name: COLUMN opsiyon_leaps.durum; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN public.opsiyon_leaps.durum IS 'leaps_var | leaps_yok (opsiyon var, 12 aydan uzun vade yok) | kaynakta_veri_yok (Alpha Vantage "Invalid/empty symbol"; opsiyonun olmadığını kanıtlamaz) | eski_veri (veri_tarihi son işlem gününden eski; ayrı sayılır)';


--
-- Name: opsiyon_leaps_istek; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.opsiyon_leaps_istek (
    permaticker bigint NOT NULL,
    ticker text NOT NULL,
    tier text,
    durum text DEFAULT 'bekliyor'::text,
    req bigint,
    at timestamp with time zone,
    deneme integer DEFAULT 0,
    hata text
);


--
-- Name: pcr_istek; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.pcr_istek (
    tarih date NOT NULL,
    hafta_sonu boolean,
    req bigint,
    at timestamp with time zone,
    durum text DEFAULT 'bekliyor'::text,
    deneme integer DEFAULT 0,
    hata text
);


--
-- Name: product_cards_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.product_cards_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: result_series_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.result_series_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: result_summary_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.result_summary_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: results_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.results_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: runner_settings; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.runner_settings (
    key text NOT NULL,
    value text NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL
);


--
-- Name: samples_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.samples_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: sec_public_float; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.sec_public_float (
    cik bigint NOT NULL,
    permaticker bigint,
    end_date date NOT NULL,
    val_usd numeric,
    accn text NOT NULL,
    form text,
    fy integer,
    fp text,
    filed date,
    frame text,
    alindi timestamp with time zone DEFAULT now()
);


--
-- Name: sec_public_float_durum; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.sec_public_float_durum (
    cik bigint NOT NULL,
    durum text,
    satir integer,
    alindi timestamp with time zone
);


--
-- Name: sec_public_float_istek; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.sec_public_float_istek (
    cik bigint NOT NULL,
    permaticker bigint,
    durum text DEFAULT 'bekliyor'::text NOT NULL,
    req bigint,
    at timestamp with time zone,
    hata text,
    deneme integer DEFAULT 0
);


--
-- Name: sec_q_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.sec_q_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: sec_req_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.sec_req_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: sh_actions; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.sh_actions (
    date date,
    action text,
    ticker text,
    name text,
    value_txt text,
    contraticker text,
    contraname text,
    value double precision
);


--
-- Name: sh_daily_req; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.sh_daily_req (
    d date NOT NULL,
    req bigint,
    status text DEFAULT 'bekliyor'::text,
    n integer,
    n_unmatched integer,
    n_rescaled integer,
    at timestamp with time zone DEFAULT now()
);


--
-- Name: sh_daily_unmatched; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.sh_daily_unmatched (
    d date NOT NULL,
    ticker text NOT NULL,
    close double precision,
    volume double precision
);


--
-- Name: sh_ea; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.sh_ea (
    permaticker bigint,
    ticker text NOT NULL,
    date date NOT NULL,
    codes text
);


--
-- Name: sh_flags; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.sh_flags (
    permaticker bigint NOT NULL,
    date date NOT NULL,
    r double precision,
    r_next double precision,
    spy double precision,
    kural text
);


--
-- Name: sh_fund; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.sh_fund (
    permaticker integer,
    ticker text NOT NULL,
    calendardate date NOT NULL,
    date date NOT NULL,
    reportperiod date,
    lastupdated date,
    eps numeric,
    epsdil numeric,
    epsusd numeric,
    netinccmn numeric,
    revenue numeric,
    sharesbas numeric,
    shareswa numeric,
    shareswadil numeric,
    sharefactor numeric,
    ncfcommon numeric,
    marketcap numeric,
    price numeric
);


--
-- Name: sh_jobs; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.sh_jobs (
    k text NOT NULL,
    url text,
    req bigint,
    status text,
    at timestamp with time zone
);


--
-- Name: sh_mcap; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.sh_mcap (
    permaticker bigint,
    ticker text,
    date date,
    mcap double precision
);


--
-- Name: sh_q; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.sh_q (
    permaticker bigint NOT NULL,
    ticker text,
    req bigint,
    status text,
    n integer,
    at timestamp with time zone
);


--
-- Name: sh_raw; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.sh_raw (
    k text NOT NULL,
    content text,
    at timestamp with time zone DEFAULT now()
);


--
-- Name: sh_sep; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.sh_sep (
    permaticker bigint NOT NULL,
    ticker text,
    date date NOT NULL,
    open double precision,
    high double precision,
    low double precision,
    close double precision,
    volume double precision,
    closeadj double precision,
    closeunadj double precision,
    lastupdated date
);


--
-- Name: sh_sp500; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.sh_sp500 (
    date date,
    action text,
    ticker text,
    name text,
    contraticker text,
    note text
);


--
-- Name: sh_tickers; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.sh_tickers (
    permaticker bigint,
    ticker text,
    name text,
    exchange text,
    isdelisted boolean,
    category text,
    cusips text,
    siccode text,
    sicsector text,
    sicindustry text,
    famaindustry text,
    sector text,
    industry text,
    scalemarketcap text,
    relatedtickers text,
    currency text,
    location text,
    firstpricedate date,
    lastpricedate date,
    secfilings text
);


--
-- Name: sh_tickers2; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.sh_tickers2 (
    permaticker bigint,
    ticker text,
    name text,
    exchange text,
    isdelisted boolean,
    category text,
    cusips text,
    siccode text,
    sicsector text,
    sicindustry text,
    famaindustry text,
    sector text,
    industry text,
    scalemarketcap text,
    relatedtickers text,
    currency text,
    location text,
    firstpricedate date,
    lastpricedate date,
    secfilings text,
    cik bigint
);


--
-- Name: shares_history; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.shares_history (
    symbol_id bigint NOT NULL,
    date date NOT NULL,
    shares numeric
);


--
-- Name: shares_sec; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.shares_sec (
    cik text NOT NULL,
    d date NOT NULL,
    shares double precision NOT NULL,
    form text,
    filed date
);


--
-- Name: sirket_bilgi; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.sirket_bilgi (
    pazar text NOT NULL,
    code text NOT NULL,
    permaticker bigint,
    symbol_id bigint,
    ad text,
    sektor text,
    endustri text,
    piyasa_degeri numeric,
    para text,
    kaynak text DEFAULT 'EODHD'::text NOT NULL,
    guncelleme timestamp with time zone DEFAULT now() NOT NULL
);


--
-- Name: TABLE sirket_bilgi; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON TABLE public.sirket_bilgi IS 'Şirket kimlik bilgisi: ad, GICS sektör/endüstri, piyasa değeri. Kaynak EODHD (ABD ve BIST için aynı sınıflama). Evren hisseleri. İlk dolum 21 Kasım 2026''da ATHunter''daki EODHD değerlerinden.';


--
-- Name: sirket_bilgi_istek; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.sirket_bilgi_istek (
    pazar text NOT NULL,
    code text NOT NULL,
    req bigint,
    at timestamp with time zone,
    durum text,
    deneme integer DEFAULT 0,
    hata text
);


--
-- Name: snapi_q_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.snapi_q_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: sp500_match; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.sp500_match (
    rid integer,
    ticker text,
    start_date date,
    end_date date,
    n_valid bigint,
    code text,
    name text,
    symbol_id bigint,
    cov numeric,
    first_date date,
    last_date date,
    adaylar text,
    grup text
);


--
-- Name: sp500_raw_rid_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.sp500_raw_rid_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: sp_cik; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.sp_cik (
    symbol_id integer,
    cik bigint
);


--
-- Name: stocknews_bos; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.stocknews_bos (
    eid bigint NOT NULL,
    denenen_tickerlar jsonb,
    cevap text
);


--
-- Name: stocknews_haber; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.stocknews_haber (
    eid bigint NOT NULL,
    permaticker bigint,
    sorgu_ticker text,
    haber_tarihi timestamp with time zone,
    baslik text,
    metin text,
    kaynak text,
    url text NOT NULL,
    tip text,
    sentiment text,
    topics jsonb,
    tickers jsonb,
    cekildi timestamp with time zone DEFAULT now()
);


--
-- Name: stocknews_istek; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.stocknews_istek (
    eid bigint NOT NULL,
    permaticker bigint,
    ticker text,
    d0d date,
    adaylar text[],
    aday_i integer DEFAULT 1,
    sayfa integer DEFAULT 1,
    durum text DEFAULT 'bekliyor'::text NOT NULL,
    req bigint,
    at timestamp with time zone,
    hata text,
    deneme integer DEFAULT 0,
    bulunan_ticker text,
    haber integer DEFAULT 0
);


--
-- Name: strategies_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.strategies_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: swing_build_queue_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.swing_build_queue_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: swing_events_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.swing_events_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: swing_labels_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.swing_labels_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: swing_rule_sets_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.swing_rule_sets_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: symbol_stats; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.symbol_stats (
    symbol_id integer NOT NULL,
    first_date date,
    last_date date,
    n_bars integer,
    suspect integer,
    warn integer,
    updated_at timestamp with time zone DEFAULT now()
);


--
-- Name: tests_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.tests_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: tl_mevduat_endeks; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.tl_mevduat_endeks (
    tarih date NOT NULL,
    faiz numeric,
    stopaj numeric,
    net_gunluk_getiri numeric,
    endeks numeric
);


--
-- Name: TABLE tl_mevduat_endeks; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON TABLE public.tl_mevduat_endeks IS 'TL mevduat (3 aya kadar, EVDS TP.TRY.MT02) net getiri endeksi, 2002-01-04=100. faiz = tarihten önceki son haftalık değer; getiri = (1+faiz×(1−stopaj)×91/365)^(gün/91)−1 (3 aylık vade dönüşü); 2010+ BIST işlem günleri, öncesi hafta içi.';


--
-- Name: tr_bedelsiz_duyuru; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.tr_bedelsiz_duyuru (
    code text,
    tarih date,
    sid bigint,
    oran numeric,
    ik numeric,
    tem numeric,
    onceki date,
    duyuru_ts timestamp without time zone,
    duyuru_idx bigint,
    duyuru_ozet text,
    duyuru_konu text,
    kenar boolean
);


--
-- Name: TABLE tr_bedelsiz_duyuru; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON TABLE public.tr_bedelsiz_duyuru IS 'BIST bedelsiz bölünmeleri ve KAP duyuru tarihleri. Kaynak: TradeLab bist_bedelsiz_ev (686 satır, olduğu gibi taşındı 2026-12-23, md5 155631ee84ea9c73ce52d82b2dd6f2e4). Eşleme otomatik yapıldı: bölünmeden önceki ilk sermaye artırımı bildirimi. Temettüden bedelsizlerde (ik = 0) ve özeti "onay / tescil / hak kullanım" içeren satırlarda tarih karar duyurusu olmayabilir. Çekim yöntemi: tradelab kart #63.';


--
-- Name: tr_bedelsiz_getiri; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.tr_bedelsiz_getiri (
    code text,
    tarih date,
    day0 date,
    mod text,
    tavan0 boolean,
    tavan_seri integer,
    p0 double precision,
    r30 double precision,
    r60 double precision,
    r120 double precision,
    xu30 double precision,
    xu60 double precision,
    xu120 double precision,
    ew30 double precision,
    ew60 double precision,
    ew120 double precision,
    r5 double precision,
    r10 double precision,
    xu5 double precision,
    xu10 double precision
);


--
-- Name: TABLE tr_bedelsiz_getiri; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON TABLE public.tr_bedelsiz_getiri IS 'BIST bedelsiz olaylarının giriş günü ve getirileri (466 olay). TradeLab bist_bedelsiz_r''den olduğu gibi taşındı (23 Aralık 2026, md5 09295a01ff4b531bccfc90cc8e103348). Türetilmiş bir ölçüm sonucudur, ham veri değildir. day0 eşlemesi tr_bedelsiz_duyuru''daki duyuru zamanına dayanır; orada bilinen eşleme hataları olabilir (KORDS örneği: bu tablodaki day0 2025-09-29, düzeltilmiş duyuru 27.07.2026).';


--
-- Name: tr_bedelsiz_kap_bildirim; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.tr_bedelsiz_kap_bildirim (
    code text,
    tarih date,
    pencere integer,
    disclosure_index bigint,
    publish_ts timestamp without time zone,
    subject text,
    summary text,
    dtype text,
    dclass text
);


--
-- Name: TABLE tr_bedelsiz_kap_bildirim; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON TABLE public.tr_bedelsiz_kap_bildirim IS 'KAP''tan çekilmiş ham bildirimler (bedelsiz olaylarının etrafındaki pencereler). TradeLab kap_bd_bildirim''den olduğu gibi taşındı (23 Aralık 2026, md5 dc9cd9cdf2028d3b3115213a246d256f). Aynı bildirim birden fazla olayın penceresine girebilir; disclosure_index tek başına anahtar değil. publish_ts İstanbul saati. Çekim yöntemi: tradelab kart #63.';


--
-- Name: tr_capinc; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.tr_capinc (
    code text NOT NULL,
    tarih date NOT NULL,
    bedelli numeric,
    bedelli_nominal numeric,
    diger numeric,
    bedelsiz_ik numeric,
    bedelsiz_tem numeric,
    sermaye numeric,
    src text DEFAULT 'ekofin'::text
);


--
-- Name: tr_code_map; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.tr_code_map (
    old text NOT NULL,
    new text,
    note text
);


--
-- Name: tr_fetch; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.tr_fetch (
    req_id bigint NOT NULL,
    symbol_id bigint,
    kind text,
    fired_at timestamp with time zone DEFAULT now(),
    status text DEFAULT 'gönderildi'::text,
    n integer,
    err text
);


--
-- Name: tr_ff; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.tr_ff (
    date date NOT NULL,
    isin text NOT NULL,
    kod text,
    ad text,
    toplam double precision,
    fiili double precision,
    oran double precision
);


--
-- Name: tr_ff_m; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.tr_ff_m (
    date date,
    isin text,
    kod text,
    code text,
    oran double precision,
    fiili double precision,
    toplam double precision
);


--
-- Name: tr_ff_q; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.tr_ff_q (
    d date NOT NULL,
    sent timestamp with time zone
);


--
-- Name: tr_flags; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.tr_flags (
    symbol_id bigint NOT NULL,
    code text,
    flag text NOT NULL,
    note text
);


--
-- Name: tr_idx_anchor; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.tr_idx_anchor (
    idx text NOT NULL,
    asof date NOT NULL,
    code text NOT NULL,
    kap_id integer
);


--
-- Name: tr_idx_anom; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.tr_idx_anom (
    idx text,
    period_start date,
    action text,
    code text,
    note text
);


--
-- Name: tr_idx_chg; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.tr_idx_chg (
    period_start date NOT NULL,
    idx text NOT NULL,
    action text NOT NULL,
    ord integer,
    code text,
    name text NOT NULL,
    src text,
    raw text,
    CONSTRAINT tr_idx_chg_action_check CHECK ((action = ANY (ARRAY['in'::text, 'out'::text])))
);


--
-- Name: tr_idx_intra; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.tr_idx_intra (
    idx text NOT NULL,
    eff date NOT NULL,
    out_code text NOT NULL,
    in_code text,
    src text
);


--
-- Name: tr_idx_mem; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.tr_idx_mem (
    idx text NOT NULL,
    period_start date NOT NULL,
    code text NOT NULL
);


--
-- Name: tr_isy; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.tr_isy (
    code text NOT NULL,
    date date NOT NULL,
    close double precision,
    high double precision,
    low double precision,
    aof double precision,
    vol_tl double precision,
    adj_close double precision,
    sermaye double precision,
    pd double precision,
    usdtry double precision
);


--
-- Name: tr_isy_q; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.tr_isy_q (
    code text NOT NULL,
    rid bigint,
    done boolean DEFAULT false,
    tries integer DEFAULT 0,
    sc integer,
    nrows integer
);


--
-- Name: tr_jumps; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.tr_jumps (
    code text,
    symbol_id bigint,
    date date,
    r_ours double precision,
    r_eod double precision
);


--
-- Name: tr_manip_excl; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.tr_manip_excl (
    symbol_id bigint NOT NULL,
    code text,
    start_d date NOT NULL,
    end_d date
);


--
-- Name: tr_manip_excl2; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.tr_manip_excl2 (
    symbol_id bigint,
    code text,
    start_d date,
    end_d date,
    max_mult double precision,
    gap_share double precision
);


--
-- Name: tr_master; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.tr_master (
    code text NOT NULL,
    status text,
    src text,
    note text
);


--
-- Name: tr_pd_istek; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.tr_pd_istek (
    code text NOT NULL,
    req bigint,
    at timestamp with time zone,
    durum text DEFAULT 'bekliyor'::text,
    deneme integer DEFAULT 0,
    veri_tarihi date,
    hata text
);


--
-- Name: tr_raw; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.tr_raw (
    symbol_id bigint NOT NULL,
    kind text NOT NULL,
    body jsonb
);


--
-- Name: tr_untradable; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.tr_untradable (
    symbol_id bigint NOT NULL,
    date date NOT NULL,
    reason text
);


--
-- Name: univ_cik; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.univ_cik (
    cik bigint,
    name text,
    sic integer,
    state_inc text,
    tickers text[],
    former text[],
    tur text
);


--
-- Name: univ_map; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.univ_map (
    cik bigint,
    code text,
    how text
);


--
-- Name: universe_ms2; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.universe_ms2 (
    year integer NOT NULL,
    rank_date date,
    symbol_id bigint NOT NULL,
    cik bigint,
    close numeric,
    shares numeric,
    mcap numeric,
    adv numeric,
    tier text,
    rk integer,
    cikis date
);


--
-- Name: us_universe; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.us_universe (
    symbol_id bigint,
    code text,
    name text,
    isin text,
    sinif text,
    dahil boolean
);


--
-- Name: veri_log; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.veri_log (
    id bigint NOT NULL,
    at timestamp with time zone DEFAULT now(),
    kapsam text,
    code text,
    symbol_id bigint,
    date date,
    sorun text,
    kanit jsonb,
    islem text,
    gerekce text,
    durum text
);


--
-- Name: TABLE veri_log; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON TABLE public.veri_log IS 'Veri düzeltme günlüğü: her kontrol/düzeltme buraya yazılır. Aynı sorunu yeniden incelemeden önce buraya bak.';


--
-- Name: veri_log_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.veri_log_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: veri_log_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.veri_log_id_seq OWNED BY public.veri_log.id;


--
-- Name: veri_supheli; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.veri_supheli (
    symbol_id bigint NOT NULL,
    d1 date NOT NULL,
    d2 date,
    log_id bigint
);


--
-- Name: TABLE veri_supheli; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON TABLE public.veri_supheli IS 'Doğrulanamayan veri: testlerde bu hisse-tarih aralığına yayılan işlemler çıkarılır.';


--
-- Name: vix_istek; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.vix_istek (
    id integer DEFAULT 1 NOT NULL,
    req bigint,
    at timestamp with time zone,
    durum text
);


--
-- Name: abd_faiz_istek id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.abd_faiz_istek ALTER COLUMN id SET DEFAULT nextval('public.abd_faiz_istek_id_seq'::regclass);


--
-- Name: bilanco_takvim_av_istek id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.bilanco_takvim_av_istek ALTER COLUMN id SET DEFAULT nextval('public.bilanco_takvim_av_istek_id_seq'::regclass);


--
-- Name: bilanco_takvim_istek id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.bilanco_takvim_istek ALTER COLUMN id SET DEFAULT nextval('public.bilanco_takvim_istek_id_seq'::regclass);


--
-- Name: ds_istek id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.ds_istek ALTER COLUMN id SET DEFAULT nextval('public.ds_istek_id_seq'::regclass);


--
-- Name: haber_er_sorgu id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.haber_er_sorgu ALTER COLUMN id SET DEFAULT nextval('public.haber_er_sorgu_id_seq'::regclass);


--
-- Name: veri_log id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.veri_log ALTER COLUMN id SET DEFAULT nextval('public.veri_log_id_seq'::regclass);


--
-- Name: abd_faiz_istek abd_faiz_istek_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.abd_faiz_istek
    ADD CONSTRAINT abd_faiz_istek_pkey PRIMARY KEY (id);


--
-- Name: bilanco_takvim_av_istek bilanco_takvim_av_istek_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.bilanco_takvim_av_istek
    ADD CONSTRAINT bilanco_takvim_av_istek_pkey PRIMARY KEY (id);


--
-- Name: bilanco_takvim_istek bilanco_takvim_istek_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.bilanco_takvim_istek
    ADD CONSTRAINT bilanco_takvim_istek_pkey PRIMARY KEY (id);


--
-- Name: bilanco_takvim bilanco_takvim_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.bilanco_takvim
    ADD CONSTRAINT bilanco_takvim_pkey PRIMARY KEY (kod, donem);


--
-- Name: bist_fund bist_fund_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.bist_fund
    ADD CONSTRAINT bist_fund_pkey PRIMARY KEY (symbol_id);


--
-- Name: bist_mali_ham bist_mali_ham_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.bist_mali_ham
    ADD CONSTRAINT bist_mali_ham_pkey PRIMARY KEY (symbol_id);


--
-- Name: bist_mali_kalem bist_mali_kalem_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.bist_mali_kalem
    ADD CONSTRAINT bist_mali_kalem_pkey PRIMARY KEY (kalem);


--
-- Name: bist_mali bist_mali_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.bist_mali
    ADD CONSTRAINT bist_mali_pkey PRIMARY KEY (symbol_id, donem, tur, kalem);


--
-- Name: bist_qa_yahoo bist_qa_yahoo_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.bist_qa_yahoo
    ADD CONSTRAINT bist_qa_yahoo_pkey PRIMARY KEY (ysym);


--
-- Name: bist_sektor bist_sektor_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.bist_sektor
    ADD CONSTRAINT bist_sektor_pkey PRIMARY KEY (symbol_id);


--
-- Name: bist_skylp_tv bist_skylp_tv_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.bist_skylp_tv
    ADD CONSTRAINT bist_skylp_tv_pkey PRIMARY KEY (date);


--
-- Name: call_transcript_bos call_transcript_bos_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.call_transcript_bos
    ADD CONSTRAINT call_transcript_bos_pkey PRIMARY KEY (eid);


--
-- Name: call_transcript call_transcript_eid_av_ceyrek_paragraf_no_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.call_transcript
    ADD CONSTRAINT call_transcript_eid_av_ceyrek_paragraf_no_key UNIQUE (eid, av_ceyrek, paragraf_no);


--
-- Name: call_transcript_istek call_transcript_istek_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.call_transcript_istek
    ADD CONSTRAINT call_transcript_istek_pkey PRIMARY KEY (eid);


--
-- Name: corp_divs corp_divs_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.corp_divs
    ADD CONSTRAINT corp_divs_pkey PRIMARY KEY (symbol_id, date);


--
-- Name: corp_fix corp_fix_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.corp_fix
    ADD CONSTRAINT corp_fix_pkey PRIMARY KEY (symbol_id, date);


--
-- Name: corp_split_fix corp_split_fix_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.corp_split_fix
    ADD CONSTRAINT corp_split_fix_pkey PRIMARY KEY (symbol_id, date);


--
-- Name: corp_splits corp_splits_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.corp_splits
    ADD CONSTRAINT corp_splits_pkey PRIMARY KEY (symbol_id, date);


--
-- Name: daily_bars daily_bars_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.daily_bars
    ADD CONSTRAINT daily_bars_pkey PRIMARY KEY (symbol_id, date);


--
-- Name: ds_8k_ek ds_8k_ek_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.ds_8k_ek
    ADD CONSTRAINT ds_8k_ek_pkey PRIMARY KEY (acc);


--
-- Name: ds_bilanco ds_bilanco_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.ds_bilanco
    ADD CONSTRAINT ds_bilanco_pkey PRIMARY KEY (permaticker, e, kaynak);


--
-- Name: ds_calisma ds_calisma_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.ds_calisma
    ADD CONSTRAINT ds_calisma_pkey PRIMARY KEY (gun);


--
-- Name: ds_grup ds_grup_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.ds_grup
    ADD CONSTRAINT ds_grup_pkey PRIMARY KEY (tier, d);


--
-- Name: ds_ham ds_ham_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.ds_ham
    ADD CONSTRAINT ds_ham_pkey PRIMARY KEY (permaticker, d);


--
-- Name: ds_istek ds_istek_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.ds_istek
    ADD CONSTRAINT ds_istek_pkey PRIMARY KEY (id);


--
-- Name: ds_kuyruk ds_kuyruk_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.ds_kuyruk
    ADD CONSTRAINT ds_kuyruk_pkey PRIMARY KEY (permaticker);


--
-- Name: ds_sec_istek ds_sec_istek_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.ds_sec_istek
    ADD CONSTRAINT ds_sec_istek_pkey PRIMARY KEY (cik);


--
-- Name: ds_sinyal ds_sinyal_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.ds_sinyal
    ADD CONSTRAINT ds_sinyal_pkey PRIMARY KEY (permaticker, gun);


--
-- Name: eps_hist eps_hist_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.eps_hist
    ADD CONSTRAINT eps_hist_pkey PRIMARY KEY (symbol_id, period);


--
-- Name: eu_aday eu_aday_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.eu_aday
    ADD CONSTRAINT eu_aday_pkey PRIMARY KEY (ticker);


--
-- Name: eu_bilanco eu_bilanco_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.eu_bilanco
    ADD CONSTRAINT eu_bilanco_pkey PRIMARY KEY (symbol_id, tarih);


--
-- Name: eu_buyukluk eu_buyukluk_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.eu_buyukluk
    ADD CONSTRAINT eu_buyukluk_pkey PRIMARY KEY (yil, symbol_id);


--
-- Name: eu_fetch eu_fetch_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.eu_fetch
    ADD CONSTRAINT eu_fetch_pkey PRIMARY KEY (symbol_id, kind);


--
-- Name: eu_qa_endeks_kar eu_qa_endeks_kar_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.eu_qa_endeks_kar
    ADD CONSTRAINT eu_qa_endeks_kar_pkey PRIMARY KEY (kod, date);


--
-- Name: eu_qa_endeks eu_qa_endeks_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.eu_qa_endeks
    ADD CONSTRAINT eu_qa_endeks_pkey PRIMARY KEY (kod, date);


--
-- Name: eu_qa_getiri eu_qa_getiri_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.eu_qa_getiri
    ADD CONSTRAINT eu_qa_getiri_pkey PRIMARY KEY (symbol_id, yil);


--
-- Name: eu_qa_gun eu_qa_gun_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.eu_qa_gun
    ADD CONSTRAINT eu_qa_gun_pkey PRIMARY KEY (exchange, date);


--
-- Name: eu_qa_hacim eu_qa_hacim_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.eu_qa_hacim
    ADD CONSTRAINT eu_qa_hacim_pkey PRIMARY KEY (exchange, yil);


--
-- Name: eu_qa_hacim_resmi eu_qa_hacim_resmi_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.eu_qa_hacim_resmi
    ADD CONSTRAINT eu_qa_hacim_resmi_pkey PRIMARY KEY (ulke, yil);


--
-- Name: eu_qa_hacim_sym eu_qa_hacim_sym_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.eu_qa_hacim_sym
    ADD CONSTRAINT eu_qa_hacim_sym_pkey PRIMARY KEY (symbol_id, yil);


--
-- Name: eu_qa_likit eu_qa_likit_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.eu_qa_likit
    ADD CONSTRAINT eu_qa_likit_pkey PRIMARY KEY (symbol_id, date);


--
-- Name: eu_qa_nom_sicrama eu_qa_nom_sicrama_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.eu_qa_nom_sicrama
    ADD CONSTRAINT eu_qa_nom_sicrama_pkey PRIMARY KEY (symbol_id, date);


--
-- Name: eu_qa_sinif eu_qa_sinif_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.eu_qa_sinif
    ADD CONSTRAINT eu_qa_sinif_pkey PRIMARY KEY (a, b);


--
-- Name: eu_qa_split_yahoo eu_qa_split_yahoo_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.eu_qa_split_yahoo
    ADD CONSTRAINT eu_qa_split_yahoo_pkey PRIMARY KEY (symbol_id);


--
-- Name: eu_qa_yahoo eu_qa_yahoo_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.eu_qa_yahoo
    ADD CONSTRAINT eu_qa_yahoo_pkey PRIMARY KEY (symbol_id, date);


--
-- Name: eu_qa_yil eu_qa_yil_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.eu_qa_yil
    ADD CONSTRAINT eu_qa_yil_pkey PRIMARY KEY (exchange, yil);


--
-- Name: evds_istek evds_istek_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.evds_istek
    ADD CONSTRAINT evds_istek_pkey PRIMARY KEY (series_code, bas);


--
-- Name: events events_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.events
    ADD CONSTRAINT events_pkey PRIMARY KEY (id);


--
-- Name: fiyat_ek_istek fiyat_ek_istek_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.fiyat_ek_istek
    ADD CONSTRAINT fiyat_ek_istek_pkey PRIMARY KEY (symbol_id);


--
-- Name: fund_snapshot fund_snapshot_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.fund_snapshot
    ADD CONSTRAINT fund_snapshot_pkey PRIMARY KEY (symbol_id);


--
-- Name: haber_er haber_er_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.haber_er
    ADD CONSTRAINT haber_er_pkey PRIMARY KEY (uri, permaticker);


--
-- Name: haber_er_sorgu haber_er_sorgu_permaticker_kw_d1_d2_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.haber_er_sorgu
    ADD CONSTRAINT haber_er_sorgu_permaticker_kw_d1_d2_key UNIQUE (permaticker, kw, d1, d2);


--
-- Name: haber_er_sorgu haber_er_sorgu_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.haber_er_sorgu
    ADD CONSTRAINT haber_er_sorgu_pkey PRIMARY KEY (id);


--
-- Name: insider_bos insider_bos_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.insider_bos
    ADD CONSTRAINT insider_bos_pkey PRIMARY KEY (eid);


--
-- Name: insider_islem insider_islem_eid_link_islem_tarihi_sahip_cik_kod_adet_fiya_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.insider_islem
    ADD CONSTRAINT insider_islem_eid_link_islem_tarihi_sahip_cik_kod_adet_fiya_key UNIQUE NULLS NOT DISTINCT (eid, link, islem_tarihi, sahip_cik, kod, adet, fiyat);


--
-- Name: insider_istek insider_istek_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.insider_istek
    ADD CONSTRAINT insider_istek_pkey PRIMARY KEY (eid);


--
-- Name: ipo_istek ipo_istek_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.ipo_istek
    ADD CONSTRAINT ipo_istek_pkey PRIMARY KEY (ay);


--
-- Name: ipo_nasdaq ipo_nasdaq_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.ipo_nasdaq
    ADD CONSTRAINT ipo_nasdaq_pkey PRIMARY KEY (deal_id);


--
-- Name: ipo ipo_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.ipo
    ADD CONSTRAINT ipo_pkey PRIMARY KEY (pazar, anahtar);


--
-- Name: kazanc_8k kazanc_8k_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.kazanc_8k
    ADD CONSTRAINT kazanc_8k_pkey PRIMARY KEY (acc);


--
-- Name: kazanc_bulten_8k kazanc_bulten_8k_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.kazanc_bulten_8k
    ADD CONSTRAINT kazanc_bulten_8k_pkey PRIMARY KEY (accession);


--
-- Name: kazanc_bulten_istek kazanc_bulten_istek_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.kazanc_bulten_istek
    ADD CONSTRAINT kazanc_bulten_istek_pkey PRIMARY KEY (permaticker, d0d);


--
-- Name: kazanc_bulten kazanc_bulten_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.kazanc_bulten
    ADD CONSTRAINT kazanc_bulten_pkey PRIMARY KEY (accession);


--
-- Name: kazanc_bulten_sinif kazanc_bulten_sinif_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.kazanc_bulten_sinif
    ADD CONSTRAINT kazanc_bulten_sinif_pkey PRIMARY KEY (accession);


--
-- Name: kazanc_bulten_sub kazanc_bulten_sub_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.kazanc_bulten_sub
    ADD CONSTRAINT kazanc_bulten_sub_pkey PRIMARY KEY (cik, sayfa);


--
-- Name: kazanc_istek kazanc_istek_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.kazanc_istek
    ADD CONSTRAINT kazanc_istek_pkey PRIMARY KEY (cik);


--
-- Name: lm_sozluk lm_sozluk_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.lm_sozluk
    ADD CONSTRAINT lm_sozluk_pkey PRIMARY KEY (kelime);


--
-- Name: macro_series_info macro_series_info_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.macro_series_info
    ADD CONSTRAINT macro_series_info_pkey PRIMARY KEY (series_code);


--
-- Name: macro_series macro_series_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.macro_series
    ADD CONSTRAINT macro_series_pkey PRIMARY KEY (series_code, date);


--
-- Name: mevduat_stopaj mevduat_stopaj_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.mevduat_stopaj
    ADD CONSTRAINT mevduat_stopaj_pkey PRIMARY KEY (baslangic);


--
-- Name: minute_bars minute_bars_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.minute_bars
    ADD CONSTRAINT minute_bars_pkey PRIMARY KEY (symbol_id, ts);


--
-- Name: ms_exclude ms_exclude_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.ms_exclude
    ADD CONSTRAINT ms_exclude_pkey PRIMARY KEY (symbol_id);


--
-- Name: ms_exclude_y ms_exclude_y_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.ms_exclude_y
    ADD CONSTRAINT ms_exclude_y_pkey PRIMARY KEY (year, symbol_id);


--
-- Name: ms_manual_excl ms_manual_excl_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.ms_manual_excl
    ADD CONSTRAINT ms_manual_excl_pkey PRIMARY KEY (code);


--
-- Name: ms_members ms_members_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.ms_members
    ADD CONSTRAINT ms_members_pkey PRIMARY KEY (year, symbol_id);


--
-- Name: ms_review ms_review_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.ms_review
    ADD CONSTRAINT ms_review_pkey PRIMARY KEY (tier, symbol_id, year);


--
-- Name: opsiyon_leaps_istek opsiyon_leaps_istek_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.opsiyon_leaps_istek
    ADD CONSTRAINT opsiyon_leaps_istek_pkey PRIMARY KEY (permaticker);


--
-- Name: opsiyon_leaps opsiyon_leaps_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.opsiyon_leaps
    ADD CONSTRAINT opsiyon_leaps_pkey PRIMARY KEY (permaticker);


--
-- Name: pcr_istek pcr_istek_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.pcr_istek
    ADD CONSTRAINT pcr_istek_pkey PRIMARY KEY (tarih);


--
-- Name: runner_settings runner_settings_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.runner_settings
    ADD CONSTRAINT runner_settings_pkey PRIMARY KEY (key);


--
-- Name: sec_public_float sec_public_float_cik_accn_end_date_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.sec_public_float
    ADD CONSTRAINT sec_public_float_cik_accn_end_date_key UNIQUE (cik, accn, end_date);


--
-- Name: sec_public_float_durum sec_public_float_durum_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.sec_public_float_durum
    ADD CONSTRAINT sec_public_float_durum_pkey PRIMARY KEY (cik);


--
-- Name: sec_public_float_istek sec_public_float_istek_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.sec_public_float_istek
    ADD CONSTRAINT sec_public_float_istek_pkey PRIMARY KEY (cik);


--
-- Name: sh_daily_req sh_daily_req_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.sh_daily_req
    ADD CONSTRAINT sh_daily_req_pkey PRIMARY KEY (d);


--
-- Name: sh_daily_unmatched sh_daily_unmatched_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.sh_daily_unmatched
    ADD CONSTRAINT sh_daily_unmatched_pkey PRIMARY KEY (d, ticker);


--
-- Name: sh_ea sh_ea_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.sh_ea
    ADD CONSTRAINT sh_ea_pkey PRIMARY KEY (ticker, date);


--
-- Name: sh_flags sh_flags_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.sh_flags
    ADD CONSTRAINT sh_flags_pkey PRIMARY KEY (permaticker, date);


--
-- Name: sh_fund sh_fund_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.sh_fund
    ADD CONSTRAINT sh_fund_pkey PRIMARY KEY (ticker, calendardate, date);


--
-- Name: sh_jobs sh_jobs_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.sh_jobs
    ADD CONSTRAINT sh_jobs_pkey PRIMARY KEY (k);


--
-- Name: sh_q sh_q_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.sh_q
    ADD CONSTRAINT sh_q_pkey PRIMARY KEY (permaticker);


--
-- Name: sh_raw sh_raw_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.sh_raw
    ADD CONSTRAINT sh_raw_pkey PRIMARY KEY (k);


--
-- Name: sh_sep sh_sep_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.sh_sep
    ADD CONSTRAINT sh_sep_pkey PRIMARY KEY (permaticker, date);


--
-- Name: shares_history shares_history_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.shares_history
    ADD CONSTRAINT shares_history_pkey PRIMARY KEY (symbol_id, date);


--
-- Name: shares_sec shares_sec_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.shares_sec
    ADD CONSTRAINT shares_sec_pkey PRIMARY KEY (cik, d, shares);


--
-- Name: sirket_bilgi_istek sirket_bilgi_istek_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.sirket_bilgi_istek
    ADD CONSTRAINT sirket_bilgi_istek_pkey PRIMARY KEY (pazar, code);


--
-- Name: sirket_bilgi sirket_bilgi_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.sirket_bilgi
    ADD CONSTRAINT sirket_bilgi_pkey PRIMARY KEY (pazar, code);


--
-- Name: stocknews_bos stocknews_bos_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.stocknews_bos
    ADD CONSTRAINT stocknews_bos_pkey PRIMARY KEY (eid);


--
-- Name: stocknews_haber stocknews_haber_eid_url_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.stocknews_haber
    ADD CONSTRAINT stocknews_haber_eid_url_key UNIQUE (eid, url);


--
-- Name: stocknews_istek stocknews_istek_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.stocknews_istek
    ADD CONSTRAINT stocknews_istek_pkey PRIMARY KEY (eid);


--
-- Name: symbol_stats symbol_stats_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.symbol_stats
    ADD CONSTRAINT symbol_stats_pkey PRIMARY KEY (symbol_id);


--
-- Name: symbols symbols_code_exchange_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.symbols
    ADD CONSTRAINT symbols_code_exchange_key UNIQUE (code, exchange);


--
-- Name: symbols symbols_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.symbols
    ADD CONSTRAINT symbols_pkey PRIMARY KEY (id);


--
-- Name: tl_mevduat_endeks tl_mevduat_endeks_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.tl_mevduat_endeks
    ADD CONSTRAINT tl_mevduat_endeks_pkey PRIMARY KEY (tarih);


--
-- Name: tr_capinc tr_capinc_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.tr_capinc
    ADD CONSTRAINT tr_capinc_pkey PRIMARY KEY (code, tarih);


--
-- Name: tr_code_map tr_code_map_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.tr_code_map
    ADD CONSTRAINT tr_code_map_pkey PRIMARY KEY (old);


--
-- Name: tr_fetch tr_fetch_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.tr_fetch
    ADD CONSTRAINT tr_fetch_pkey PRIMARY KEY (req_id);


--
-- Name: tr_ff tr_ff_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.tr_ff
    ADD CONSTRAINT tr_ff_pkey PRIMARY KEY (date, isin);


--
-- Name: tr_ff_q tr_ff_q_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.tr_ff_q
    ADD CONSTRAINT tr_ff_q_pkey PRIMARY KEY (d);


--
-- Name: tr_flags tr_flags_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.tr_flags
    ADD CONSTRAINT tr_flags_pkey PRIMARY KEY (symbol_id, flag);


--
-- Name: tr_idx_anchor tr_idx_anchor_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.tr_idx_anchor
    ADD CONSTRAINT tr_idx_anchor_pkey PRIMARY KEY (idx, asof, code);


--
-- Name: tr_idx_chg tr_idx_chg_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.tr_idx_chg
    ADD CONSTRAINT tr_idx_chg_pkey PRIMARY KEY (period_start, idx, action, name);


--
-- Name: tr_idx_intra tr_idx_intra_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.tr_idx_intra
    ADD CONSTRAINT tr_idx_intra_pkey PRIMARY KEY (idx, eff, out_code);


--
-- Name: tr_idx_mem tr_idx_mem_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.tr_idx_mem
    ADD CONSTRAINT tr_idx_mem_pkey PRIMARY KEY (idx, period_start, code);


--
-- Name: tr_isy tr_isy_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.tr_isy
    ADD CONSTRAINT tr_isy_pkey PRIMARY KEY (code, date);


--
-- Name: tr_isy_q tr_isy_q_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.tr_isy_q
    ADD CONSTRAINT tr_isy_q_pkey PRIMARY KEY (code);


--
-- Name: tr_manip_excl tr_manip_excl_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.tr_manip_excl
    ADD CONSTRAINT tr_manip_excl_pkey PRIMARY KEY (symbol_id, start_d);


--
-- Name: tr_master tr_master_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.tr_master
    ADD CONSTRAINT tr_master_pkey PRIMARY KEY (code);


--
-- Name: tr_pd_istek tr_pd_istek_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.tr_pd_istek
    ADD CONSTRAINT tr_pd_istek_pkey PRIMARY KEY (code);


--
-- Name: tr_raw tr_raw_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.tr_raw
    ADD CONSTRAINT tr_raw_pkey PRIMARY KEY (symbol_id, kind);


--
-- Name: tr_untradable tr_untradable_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.tr_untradable
    ADD CONSTRAINT tr_untradable_pkey PRIMARY KEY (symbol_id, date);


--
-- Name: universe_ms2 universe_ms2_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.universe_ms2
    ADD CONSTRAINT universe_ms2_pkey PRIMARY KEY (year, symbol_id);


--
-- Name: us_univ us_univ_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.us_univ
    ADD CONSTRAINT us_univ_pkey PRIMARY KEY (year, permaticker);


--
-- Name: veri_log veri_log_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.veri_log
    ADD CONSTRAINT veri_log_pkey PRIMARY KEY (id);


--
-- Name: veri_supheli veri_supheli_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.veri_supheli
    ADD CONSTRAINT veri_supheli_pkey PRIMARY KEY (symbol_id, d1);


--
-- Name: vix_istek vix_istek_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.vix_istek
    ADD CONSTRAINT vix_istek_pkey PRIMARY KEY (id);


--
-- Name: bilanco_takvim_permaticker_report_date_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX bilanco_takvim_permaticker_report_date_idx ON public.bilanco_takvim USING btree (permaticker, report_date);


--
-- Name: bilanco_takvim_report_date_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX bilanco_takvim_report_date_idx ON public.bilanco_takvim USING btree (report_date);


--
-- Name: eodhd_ipo_u; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX eodhd_ipo_u ON public.eodhd_ipo USING btree (code, COALESCE(start_date, '1900-01-01'::date), COALESCE(filing_date, '1900-01-01'::date), COALESCE(shares, ('-1'::integer)::numeric), COALESCE(deal_type, ''::text));


--
-- Name: eu_qa_sicrama_i; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX eu_qa_sicrama_i ON public.eu_qa_sicrama USING btree (symbol_id, tur, date);


--
-- Name: events_symbol_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX events_symbol_idx ON public.events USING btree (symbol_id);


--
-- Name: events_type_date_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX events_type_date_idx ON public.events USING btree (event_type, event_date);


--
-- Name: haber_er_permaticker_yayin_utc_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX haber_er_permaticker_yayin_utc_idx ON public.haber_er USING btree (permaticker, yayin_utc);


--
-- Name: kazanc_8k_kabul_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX kazanc_8k_kabul_idx ON public.kazanc_8k USING btree (kabul);


--
-- Name: kazanc_8k_permaticker_kabul_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX kazanc_8k_permaticker_kabul_idx ON public.kazanc_8k USING btree (permaticker, kabul);


--
-- Name: kazanc_bulten_8k_ck; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX kazanc_bulten_8k_ck ON public.kazanc_bulten_8k USING btree (cik, kabul);


--
-- Name: ms_members_symbol_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ms_members_symbol_idx ON public.ms_members USING btree (symbol_id, cluster);


--
-- Name: sh_actions_td; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX sh_actions_td ON public.sh_actions USING btree (ticker, date);


--
-- Name: sh_ea_pd; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX sh_ea_pd ON public.sh_ea USING btree (permaticker, date);


--
-- Name: sh_fund_p; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX sh_fund_p ON public.sh_fund USING btree (permaticker, calendardate, date);


--
-- Name: sh_sep_date_i; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX sh_sep_date_i ON public.sh_sep USING btree (date);


--
-- Name: sh_tickers2_pk; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX sh_tickers2_pk ON public.sh_tickers2 USING btree (permaticker);


--
-- Name: sh_tickers2_t; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX sh_tickers2_t ON public.sh_tickers2 USING btree (ticker);


--
-- Name: sirket_bilgi_permaticker_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX sirket_bilgi_permaticker_idx ON public.sirket_bilgi USING btree (permaticker);


--
-- Name: sirket_bilgi_symbol_id_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX sirket_bilgi_symbol_id_idx ON public.sirket_bilgi USING btree (symbol_id);


--
-- Name: tr_ff_m_ix; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX tr_ff_m_ix ON public.tr_ff_m USING btree (code, date);


--
-- Name: us_universe_symbol_id_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX us_universe_symbol_id_idx ON public.us_universe USING btree (symbol_id);


--
-- Name: corp_divs corp_divs_symbol_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.corp_divs
    ADD CONSTRAINT corp_divs_symbol_id_fkey FOREIGN KEY (symbol_id) REFERENCES public.symbols(id) ON DELETE CASCADE NOT VALID;


--
-- Name: corp_split_fix corp_split_fix_symbol_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.corp_split_fix
    ADD CONSTRAINT corp_split_fix_symbol_id_fkey FOREIGN KEY (symbol_id) REFERENCES public.symbols(id) NOT VALID;


--
-- Name: corp_splits corp_splits_symbol_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.corp_splits
    ADD CONSTRAINT corp_splits_symbol_id_fkey FOREIGN KEY (symbol_id) REFERENCES public.symbols(id) ON DELETE CASCADE NOT VALID;


--
-- Name: daily_bars daily_bars_symbol_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.daily_bars
    ADD CONSTRAINT daily_bars_symbol_id_fkey FOREIGN KEY (symbol_id) REFERENCES public.symbols(id) ON DELETE CASCADE NOT VALID;


--
-- Name: eps_hist eps_hist_symbol_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.eps_hist
    ADD CONSTRAINT eps_hist_symbol_id_fkey FOREIGN KEY (symbol_id) REFERENCES public.symbols(id) NOT VALID;


--
-- Name: events events_symbol_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.events
    ADD CONSTRAINT events_symbol_id_fkey FOREIGN KEY (symbol_id) REFERENCES public.symbols(id) ON DELETE CASCADE NOT VALID;


--
-- Name: fund_snapshot fund_snapshot_symbol_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.fund_snapshot
    ADD CONSTRAINT fund_snapshot_symbol_id_fkey FOREIGN KEY (symbol_id) REFERENCES public.symbols(id) ON DELETE CASCADE NOT VALID;


--
-- Name: haber_er haber_er_sorgu_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.haber_er
    ADD CONSTRAINT haber_er_sorgu_id_fkey FOREIGN KEY (sorgu_id) REFERENCES public.haber_er_sorgu(id);


--
-- Name: minute_bars minute_bars_symbol_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.minute_bars
    ADD CONSTRAINT minute_bars_symbol_id_fkey FOREIGN KEY (symbol_id) REFERENCES public.symbols(id) ON DELETE CASCADE NOT VALID;


--
-- Name: shares_history shares_history_symbol_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.shares_history
    ADD CONSTRAINT shares_history_symbol_id_fkey FOREIGN KEY (symbol_id) REFERENCES public.symbols(id) ON DELETE CASCADE NOT VALID;


--
-- Name: symbol_stats symbol_stats_symbol_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.symbol_stats
    ADD CONSTRAINT symbol_stats_symbol_id_fkey FOREIGN KEY (symbol_id) REFERENCES public.symbols(id) ON DELETE CASCADE NOT VALID;


--
-- Name: abd_faiz_istek; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.abd_faiz_istek ENABLE ROW LEVEL SECURITY;

--
-- Name: daily_bars auth_all; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY auth_all ON public.daily_bars TO authenticated USING (true) WITH CHECK (true);


--
-- Name: events auth_all; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY auth_all ON public.events TO authenticated USING (true) WITH CHECK (true);


--
-- Name: macro_series auth_all; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY auth_all ON public.macro_series TO authenticated USING (true) WITH CHECK (true);


--
-- Name: macro_series_info auth_all; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY auth_all ON public.macro_series_info TO authenticated USING (true) WITH CHECK (true);


--
-- Name: minute_bars auth_all; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY auth_all ON public.minute_bars TO authenticated USING (true) WITH CHECK (true);


--
-- Name: symbols auth_all; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY auth_all ON public.symbols TO authenticated USING (true) WITH CHECK (true);


--
-- Name: corp_divs auth_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY auth_read ON public.corp_divs FOR SELECT TO authenticated USING (true);


--
-- Name: corp_splits auth_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY auth_read ON public.corp_splits FOR SELECT TO authenticated USING (true);


--
-- Name: symbol_stats auth_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY auth_read ON public.symbol_stats FOR SELECT TO authenticated USING (true);


--
-- Name: bilanco_takvim; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.bilanco_takvim ENABLE ROW LEVEL SECURITY;

--
-- Name: bilanco_takvim_av_istek; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.bilanco_takvim_av_istek ENABLE ROW LEVEL SECURITY;

--
-- Name: bilanco_takvim_istek; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.bilanco_takvim_istek ENABLE ROW LEVEL SECURITY;

--
-- Name: bist_bilanco_ham; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.bist_bilanco_ham ENABLE ROW LEVEL SECURITY;

--
-- Name: bist_fund; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.bist_fund ENABLE ROW LEVEL SECURITY;

--
-- Name: bist_mali; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.bist_mali ENABLE ROW LEVEL SECURITY;

--
-- Name: bist_mali_ham; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.bist_mali_ham ENABLE ROW LEVEL SECURITY;

--
-- Name: bist_mali_kalem; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.bist_mali_kalem ENABLE ROW LEVEL SECURITY;

--
-- Name: bist_qa_dolgu; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.bist_qa_dolgu ENABLE ROW LEVEL SECURITY;

--
-- Name: bist_qa_yahoo; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.bist_qa_yahoo ENABLE ROW LEVEL SECURITY;

--
-- Name: bist_sektor; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.bist_sektor ENABLE ROW LEVEL SECURITY;

--
-- Name: bist_skylp_tv; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.bist_skylp_tv ENABLE ROW LEVEL SECURITY;

--
-- Name: call_transcript; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.call_transcript ENABLE ROW LEVEL SECURITY;

--
-- Name: call_transcript_bos; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.call_transcript_bos ENABLE ROW LEVEL SECURITY;

--
-- Name: call_transcript_istek; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.call_transcript_istek ENABLE ROW LEVEL SECURITY;

--
-- Name: corp_divs; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.corp_divs ENABLE ROW LEVEL SECURITY;

--
-- Name: corp_fix; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.corp_fix ENABLE ROW LEVEL SECURITY;

--
-- Name: corp_split_fix; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.corp_split_fix ENABLE ROW LEVEL SECURITY;

--
-- Name: corp_splits; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.corp_splits ENABLE ROW LEVEL SECURITY;

--
-- Name: daily_bars; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.daily_bars ENABLE ROW LEVEL SECURITY;

--
-- Name: ds_8k_ek; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.ds_8k_ek ENABLE ROW LEVEL SECURITY;

--
-- Name: ds_bilanco; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.ds_bilanco ENABLE ROW LEVEL SECURITY;

--
-- Name: ds_calisma; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.ds_calisma ENABLE ROW LEVEL SECURITY;

--
-- Name: ds_grup; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.ds_grup ENABLE ROW LEVEL SECURITY;

--
-- Name: ds_ham; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.ds_ham ENABLE ROW LEVEL SECURITY;

--
-- Name: ds_istek; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.ds_istek ENABLE ROW LEVEL SECURITY;

--
-- Name: ds_kuyruk; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.ds_kuyruk ENABLE ROW LEVEL SECURITY;

--
-- Name: ds_sec_istek; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.ds_sec_istek ENABLE ROW LEVEL SECURITY;

--
-- Name: ds_sinyal; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.ds_sinyal ENABLE ROW LEVEL SECURITY;

--
-- Name: eodhd_ipo; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.eodhd_ipo ENABLE ROW LEVEL SECURITY;

--
-- Name: eps_hist; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.eps_hist ENABLE ROW LEVEL SECURITY;

--
-- Name: eu_aday; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.eu_aday ENABLE ROW LEVEL SECURITY;

--
-- Name: eu_bilanco; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.eu_bilanco ENABLE ROW LEVEL SECURITY;

--
-- Name: eu_buyukluk; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.eu_buyukluk ENABLE ROW LEVEL SECURITY;

--
-- Name: eu_fetch; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.eu_fetch ENABLE ROW LEVEL SECURITY;

--
-- Name: eu_onar_log; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.eu_onar_log ENABLE ROW LEVEL SECURITY;

--
-- Name: eu_qa_endeks; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.eu_qa_endeks ENABLE ROW LEVEL SECURITY;

--
-- Name: eu_qa_endeks_kar; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.eu_qa_endeks_kar ENABLE ROW LEVEL SECURITY;

--
-- Name: eu_qa_getiri; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.eu_qa_getiri ENABLE ROW LEVEL SECURITY;

--
-- Name: eu_qa_gun; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.eu_qa_gun ENABLE ROW LEVEL SECURITY;

--
-- Name: eu_qa_hacim; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.eu_qa_hacim ENABLE ROW LEVEL SECURITY;

--
-- Name: eu_qa_hacim_resmi; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.eu_qa_hacim_resmi ENABLE ROW LEVEL SECURITY;

--
-- Name: eu_qa_hacim_sym; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.eu_qa_hacim_sym ENABLE ROW LEVEL SECURITY;

--
-- Name: eu_qa_likit; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.eu_qa_likit ENABLE ROW LEVEL SECURITY;

--
-- Name: eu_qa_nom_sicrama; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.eu_qa_nom_sicrama ENABLE ROW LEVEL SECURITY;

--
-- Name: eu_qa_sicrama; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.eu_qa_sicrama ENABLE ROW LEVEL SECURITY;

--
-- Name: eu_qa_sinif; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.eu_qa_sinif ENABLE ROW LEVEL SECURITY;

--
-- Name: eu_qa_spin_test; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.eu_qa_spin_test ENABLE ROW LEVEL SECURITY;

--
-- Name: eu_qa_split_karsi; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.eu_qa_split_karsi ENABLE ROW LEVEL SECURITY;

--
-- Name: eu_qa_split_yahoo; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.eu_qa_split_yahoo ENABLE ROW LEVEL SECURITY;

--
-- Name: eu_qa_tick; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.eu_qa_tick ENABLE ROW LEVEL SECURITY;

--
-- Name: eu_qa_yahoo; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.eu_qa_yahoo ENABLE ROW LEVEL SECURITY;

--
-- Name: eu_qa_yil; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.eu_qa_yil ENABLE ROW LEVEL SECURITY;

--
-- Name: eu_split_duzelt; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.eu_split_duzelt ENABLE ROW LEVEL SECURITY;

--
-- Name: eu_split_duzelt_once; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.eu_split_duzelt_once ENABLE ROW LEVEL SECURITY;

--
-- Name: eu_volraw_duzelt; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.eu_volraw_duzelt ENABLE ROW LEVEL SECURITY;

--
-- Name: eu_yer_tutucu_sil; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.eu_yer_tutucu_sil ENABLE ROW LEVEL SECURITY;

--
-- Name: evds_istek; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.evds_istek ENABLE ROW LEVEL SECURITY;

--
-- Name: events; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.events ENABLE ROW LEVEL SECURITY;

--
-- Name: fiyat_ek_istek; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.fiyat_ek_istek ENABLE ROW LEVEL SECURITY;

--
-- Name: fund_snapshot; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.fund_snapshot ENABLE ROW LEVEL SECURITY;

--
-- Name: fund_snapshot fund_snapshot_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY fund_snapshot_read ON public.fund_snapshot FOR SELECT TO authenticated USING (true);


--
-- Name: haber_er; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.haber_er ENABLE ROW LEVEL SECURITY;

--
-- Name: haber_er_sorgu; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.haber_er_sorgu ENABLE ROW LEVEL SECURITY;

--
-- Name: insider_bos; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.insider_bos ENABLE ROW LEVEL SECURITY;

--
-- Name: insider_islem; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.insider_islem ENABLE ROW LEVEL SECURITY;

--
-- Name: insider_istek; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.insider_istek ENABLE ROW LEVEL SECURITY;

--
-- Name: ipo; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.ipo ENABLE ROW LEVEL SECURITY;

--
-- Name: ipo_istek; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.ipo_istek ENABLE ROW LEVEL SECURITY;

--
-- Name: ipo_nasdaq; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.ipo_nasdaq ENABLE ROW LEVEL SECURITY;

--
-- Name: bilanco_takvim kapi_oku; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku ON public.bilanco_takvim FOR SELECT TO tradelab_reader USING (true);


--
-- Name: bist_mali kapi_oku; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku ON public.bist_mali FOR SELECT TO tradelab_reader USING (true);


--
-- Name: bist_mali_ham kapi_oku; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku ON public.bist_mali_ham FOR SELECT TO tradelab_reader USING (true);


--
-- Name: bist_mali_kalem kapi_oku; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku ON public.bist_mali_kalem FOR SELECT TO tradelab_reader USING (true);


--
-- Name: bist_sektor kapi_oku; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku ON public.bist_sektor FOR SELECT TO tradelab_reader USING (true);


--
-- Name: call_transcript kapi_oku; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku ON public.call_transcript FOR SELECT TO tradelab_reader USING (true);


--
-- Name: call_transcript_bos kapi_oku; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku ON public.call_transcript_bos FOR SELECT TO tradelab_reader USING (true);


--
-- Name: corp_divs kapi_oku; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku ON public.corp_divs FOR SELECT TO tradelab_reader USING (true);


--
-- Name: corp_fix kapi_oku; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku ON public.corp_fix FOR SELECT TO tradelab_reader USING (true);


--
-- Name: corp_splits kapi_oku; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku ON public.corp_splits FOR SELECT TO tradelab_reader USING (true);


--
-- Name: daily_bars kapi_oku; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku ON public.daily_bars FOR SELECT TO tradelab_reader USING (true);


--
-- Name: ds_sinyal kapi_oku; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku ON public.ds_sinyal FOR SELECT TO tradelab_reader USING (true);


--
-- Name: eu_bilanco kapi_oku; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku ON public.eu_bilanco FOR SELECT TO tradelab_reader USING (true);


--
-- Name: eu_buyukluk kapi_oku; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku ON public.eu_buyukluk FOR SELECT TO tradelab_reader USING (true);


--
-- Name: haber_er kapi_oku; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku ON public.haber_er FOR SELECT TO tradelab_reader USING (true);


--
-- Name: haber_er_sorgu kapi_oku; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku ON public.haber_er_sorgu FOR SELECT TO tradelab_reader USING (true);


--
-- Name: insider_bos kapi_oku; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku ON public.insider_bos FOR SELECT TO tradelab_reader USING (true);


--
-- Name: insider_islem kapi_oku; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku ON public.insider_islem FOR SELECT TO tradelab_reader USING (true);


--
-- Name: ipo kapi_oku; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku ON public.ipo FOR SELECT TO tradelab_reader USING (true);


--
-- Name: kazanc_8k kapi_oku; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku ON public.kazanc_8k FOR SELECT TO tradelab_reader USING (true);


--
-- Name: kazanc_bulten kapi_oku; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku ON public.kazanc_bulten FOR SELECT TO tradelab_reader USING (true);


--
-- Name: kazanc_bulten_sinif kapi_oku; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku ON public.kazanc_bulten_sinif FOR SELECT TO tradelab_reader USING (true);


--
-- Name: lm_sozluk kapi_oku; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku ON public.lm_sozluk FOR SELECT TO tradelab_reader USING (true);


--
-- Name: macro_series kapi_oku; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku ON public.macro_series FOR SELECT TO tradelab_reader USING (true);


--
-- Name: macro_series_info kapi_oku; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku ON public.macro_series_info FOR SELECT TO tradelab_reader USING (true);


--
-- Name: mevduat_stopaj kapi_oku; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku ON public.mevduat_stopaj FOR SELECT TO tradelab_reader USING (true);


--
-- Name: minute_bars kapi_oku; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku ON public.minute_bars FOR SELECT TO tradelab_reader USING (true);


--
-- Name: ms_exclude kapi_oku; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku ON public.ms_exclude FOR SELECT TO tradelab_reader USING (true);


--
-- Name: ms_exclude_y kapi_oku; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku ON public.ms_exclude_y FOR SELECT TO tradelab_reader USING (true);


--
-- Name: ms_manual_excl kapi_oku; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku ON public.ms_manual_excl FOR SELECT TO tradelab_reader USING (true);


--
-- Name: ms_members kapi_oku; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku ON public.ms_members FOR SELECT TO tradelab_reader USING (true);


--
-- Name: sec_public_float kapi_oku; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku ON public.sec_public_float FOR SELECT TO tradelab_reader USING (true);


--
-- Name: sec_public_float_durum kapi_oku; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku ON public.sec_public_float_durum FOR SELECT TO tradelab_reader USING (true);


--
-- Name: sh_actions kapi_oku; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku ON public.sh_actions FOR SELECT TO tradelab_reader USING (true);


--
-- Name: sh_ea kapi_oku; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku ON public.sh_ea FOR SELECT TO tradelab_reader USING (true);


--
-- Name: sh_flags kapi_oku; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku ON public.sh_flags FOR SELECT TO tradelab_reader USING (true);


--
-- Name: sh_fund kapi_oku; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku ON public.sh_fund FOR SELECT TO tradelab_reader USING (true);


--
-- Name: sh_mcap kapi_oku; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku ON public.sh_mcap FOR SELECT TO tradelab_reader USING (true);


--
-- Name: sh_sep kapi_oku; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku ON public.sh_sep FOR SELECT TO tradelab_reader USING (true);


--
-- Name: sh_sp500 kapi_oku; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku ON public.sh_sp500 FOR SELECT TO tradelab_reader USING (true);


--
-- Name: sh_tickers kapi_oku; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku ON public.sh_tickers FOR SELECT TO tradelab_reader USING (true);


--
-- Name: sh_tickers2 kapi_oku; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku ON public.sh_tickers2 FOR SELECT TO tradelab_reader USING (true);


--
-- Name: shares_history kapi_oku; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku ON public.shares_history FOR SELECT TO tradelab_reader USING (true);


--
-- Name: shares_sec kapi_oku; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku ON public.shares_sec FOR SELECT TO tradelab_reader USING (true);


--
-- Name: sirket_bilgi kapi_oku; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku ON public.sirket_bilgi FOR SELECT TO tradelab_reader USING (true);


--
-- Name: sp500_periods kapi_oku; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku ON public.sp500_periods FOR SELECT TO tradelab_reader USING (true);


--
-- Name: stocknews_bos kapi_oku; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku ON public.stocknews_bos FOR SELECT TO tradelab_reader USING (true);


--
-- Name: stocknews_haber kapi_oku; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku ON public.stocknews_haber FOR SELECT TO tradelab_reader USING (true);


--
-- Name: symbol_stats kapi_oku; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku ON public.symbol_stats FOR SELECT TO tradelab_reader USING (true);


--
-- Name: symbols kapi_oku; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku ON public.symbols FOR SELECT TO tradelab_reader USING (true);


--
-- Name: tl_mevduat_endeks kapi_oku; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku ON public.tl_mevduat_endeks FOR SELECT TO tradelab_reader USING (true);


--
-- Name: tr_bedelsiz_duyuru kapi_oku; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku ON public.tr_bedelsiz_duyuru FOR SELECT TO tradelab_reader USING (true);


--
-- Name: tr_bedelsiz_getiri kapi_oku; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku ON public.tr_bedelsiz_getiri FOR SELECT TO tradelab_reader USING (true);


--
-- Name: tr_bedelsiz_kap_bildirim kapi_oku; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku ON public.tr_bedelsiz_kap_bildirim FOR SELECT TO tradelab_reader USING (true);


--
-- Name: tr_capinc kapi_oku; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku ON public.tr_capinc FOR SELECT TO tradelab_reader USING (true);


--
-- Name: tr_code_map kapi_oku; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku ON public.tr_code_map FOR SELECT TO tradelab_reader USING (true);


--
-- Name: tr_ff kapi_oku; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku ON public.tr_ff FOR SELECT TO tradelab_reader USING (true);


--
-- Name: tr_ff_m kapi_oku; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku ON public.tr_ff_m FOR SELECT TO tradelab_reader USING (true);


--
-- Name: tr_flags kapi_oku; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku ON public.tr_flags FOR SELECT TO tradelab_reader USING (true);


--
-- Name: tr_idx_mem kapi_oku; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku ON public.tr_idx_mem FOR SELECT TO tradelab_reader USING (true);


--
-- Name: tr_isy kapi_oku; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku ON public.tr_isy FOR SELECT TO tradelab_reader USING (true);


--
-- Name: tr_jumps kapi_oku; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku ON public.tr_jumps FOR SELECT TO tradelab_reader USING (true);


--
-- Name: tr_manip_excl kapi_oku; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku ON public.tr_manip_excl FOR SELECT TO tradelab_reader USING (true);


--
-- Name: tr_manip_excl2 kapi_oku; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku ON public.tr_manip_excl2 FOR SELECT TO tradelab_reader USING (true);


--
-- Name: tr_master kapi_oku; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku ON public.tr_master FOR SELECT TO tradelab_reader USING (true);


--
-- Name: tr_untradable kapi_oku; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku ON public.tr_untradable FOR SELECT TO tradelab_reader USING (true);


--
-- Name: univ_cik kapi_oku; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku ON public.univ_cik FOR SELECT TO tradelab_reader USING (true);


--
-- Name: univ_map kapi_oku; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku ON public.univ_map FOR SELECT TO tradelab_reader USING (true);


--
-- Name: universe_ms2 kapi_oku; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku ON public.universe_ms2 FOR SELECT TO tradelab_reader USING (true);


--
-- Name: us_univ kapi_oku; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku ON public.us_univ FOR SELECT TO tradelab_reader USING (true);


--
-- Name: us_universe kapi_oku; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku ON public.us_universe FOR SELECT TO tradelab_reader USING (true);


--
-- Name: veri_log kapi_oku; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku ON public.veri_log FOR SELECT TO tradelab_reader USING (true);


--
-- Name: veri_supheli kapi_oku; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku ON public.veri_supheli FOR SELECT TO tradelab_reader USING (true);


--
-- Name: bilanco_takvim kapi_oku_ath; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku_ath ON public.bilanco_takvim FOR SELECT TO athunter_reader USING (true);


--
-- Name: corp_divs kapi_oku_ath; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku_ath ON public.corp_divs FOR SELECT TO athunter_reader USING (true);


--
-- Name: corp_fix kapi_oku_ath; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku_ath ON public.corp_fix FOR SELECT TO athunter_reader USING (true);


--
-- Name: corp_splits kapi_oku_ath; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku_ath ON public.corp_splits FOR SELECT TO athunter_reader USING (true);


--
-- Name: daily_bars kapi_oku_ath; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku_ath ON public.daily_bars FOR SELECT TO athunter_reader USING (true);


--
-- Name: ds_sinyal kapi_oku_ath; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku_ath ON public.ds_sinyal FOR SELECT TO athunter_reader USING (true);


--
-- Name: ipo kapi_oku_ath; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku_ath ON public.ipo FOR SELECT TO athunter_reader USING (true);


--
-- Name: kazanc_8k kapi_oku_ath; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku_ath ON public.kazanc_8k FOR SELECT TO athunter_reader USING (true);


--
-- Name: kazanc_bulten_8k kapi_oku_ath; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku_ath ON public.kazanc_bulten_8k FOR SELECT TO athunter_reader USING (true);


--
-- Name: kazanc_bulten_sinif kapi_oku_ath; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku_ath ON public.kazanc_bulten_sinif FOR SELECT TO athunter_reader USING (true);


--
-- Name: macro_series kapi_oku_ath; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku_ath ON public.macro_series FOR SELECT TO athunter_reader USING (true);


--
-- Name: macro_series_info kapi_oku_ath; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku_ath ON public.macro_series_info FOR SELECT TO athunter_reader USING (true);


--
-- Name: mevduat_stopaj kapi_oku_ath; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku_ath ON public.mevduat_stopaj FOR SELECT TO athunter_reader USING (true);


--
-- Name: minute_bars kapi_oku_ath; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku_ath ON public.minute_bars FOR SELECT TO athunter_reader USING (true);


--
-- Name: ms_exclude kapi_oku_ath; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku_ath ON public.ms_exclude FOR SELECT TO athunter_reader USING (true);


--
-- Name: ms_exclude_y kapi_oku_ath; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku_ath ON public.ms_exclude_y FOR SELECT TO athunter_reader USING (true);


--
-- Name: ms_manual_excl kapi_oku_ath; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku_ath ON public.ms_manual_excl FOR SELECT TO athunter_reader USING (true);


--
-- Name: ms_members kapi_oku_ath; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku_ath ON public.ms_members FOR SELECT TO athunter_reader USING (true);


--
-- Name: sec_public_float kapi_oku_ath; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku_ath ON public.sec_public_float FOR SELECT TO athunter_reader USING (true);


--
-- Name: sec_public_float_durum kapi_oku_ath; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku_ath ON public.sec_public_float_durum FOR SELECT TO athunter_reader USING (true);


--
-- Name: sh_actions kapi_oku_ath; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku_ath ON public.sh_actions FOR SELECT TO athunter_reader USING (true);


--
-- Name: sh_ea kapi_oku_ath; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku_ath ON public.sh_ea FOR SELECT TO athunter_reader USING (true);


--
-- Name: sh_flags kapi_oku_ath; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku_ath ON public.sh_flags FOR SELECT TO athunter_reader USING (true);


--
-- Name: sh_fund kapi_oku_ath; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku_ath ON public.sh_fund FOR SELECT TO athunter_reader USING (true);


--
-- Name: sh_mcap kapi_oku_ath; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku_ath ON public.sh_mcap FOR SELECT TO athunter_reader USING (true);


--
-- Name: sh_sep kapi_oku_ath; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku_ath ON public.sh_sep FOR SELECT TO athunter_reader USING (true);


--
-- Name: sh_sp500 kapi_oku_ath; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku_ath ON public.sh_sp500 FOR SELECT TO athunter_reader USING (true);


--
-- Name: sh_tickers kapi_oku_ath; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku_ath ON public.sh_tickers FOR SELECT TO athunter_reader USING (true);


--
-- Name: sh_tickers2 kapi_oku_ath; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku_ath ON public.sh_tickers2 FOR SELECT TO athunter_reader USING (true);


--
-- Name: shares_history kapi_oku_ath; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku_ath ON public.shares_history FOR SELECT TO athunter_reader USING (true);


--
-- Name: shares_sec kapi_oku_ath; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku_ath ON public.shares_sec FOR SELECT TO athunter_reader USING (true);


--
-- Name: sirket_bilgi kapi_oku_ath; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku_ath ON public.sirket_bilgi FOR SELECT TO athunter_reader USING (true);


--
-- Name: sp500_periods kapi_oku_ath; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku_ath ON public.sp500_periods FOR SELECT TO athunter_reader USING (true);


--
-- Name: symbol_stats kapi_oku_ath; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku_ath ON public.symbol_stats FOR SELECT TO athunter_reader USING (true);


--
-- Name: symbols kapi_oku_ath; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku_ath ON public.symbols FOR SELECT TO athunter_reader USING (true);


--
-- Name: tl_mevduat_endeks kapi_oku_ath; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku_ath ON public.tl_mevduat_endeks FOR SELECT TO athunter_reader USING (true);


--
-- Name: tr_capinc kapi_oku_ath; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku_ath ON public.tr_capinc FOR SELECT TO athunter_reader USING (true);


--
-- Name: tr_code_map kapi_oku_ath; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku_ath ON public.tr_code_map FOR SELECT TO athunter_reader USING (true);


--
-- Name: tr_ff kapi_oku_ath; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku_ath ON public.tr_ff FOR SELECT TO athunter_reader USING (true);


--
-- Name: tr_ff_m kapi_oku_ath; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku_ath ON public.tr_ff_m FOR SELECT TO athunter_reader USING (true);


--
-- Name: tr_flags kapi_oku_ath; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku_ath ON public.tr_flags FOR SELECT TO athunter_reader USING (true);


--
-- Name: tr_idx_mem kapi_oku_ath; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku_ath ON public.tr_idx_mem FOR SELECT TO athunter_reader USING (true);


--
-- Name: tr_isy kapi_oku_ath; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku_ath ON public.tr_isy FOR SELECT TO athunter_reader USING (true);


--
-- Name: tr_jumps kapi_oku_ath; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku_ath ON public.tr_jumps FOR SELECT TO athunter_reader USING (true);


--
-- Name: tr_manip_excl kapi_oku_ath; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku_ath ON public.tr_manip_excl FOR SELECT TO athunter_reader USING (true);


--
-- Name: tr_manip_excl2 kapi_oku_ath; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku_ath ON public.tr_manip_excl2 FOR SELECT TO athunter_reader USING (true);


--
-- Name: tr_master kapi_oku_ath; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku_ath ON public.tr_master FOR SELECT TO athunter_reader USING (true);


--
-- Name: tr_untradable kapi_oku_ath; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku_ath ON public.tr_untradable FOR SELECT TO athunter_reader USING (true);


--
-- Name: univ_cik kapi_oku_ath; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku_ath ON public.univ_cik FOR SELECT TO athunter_reader USING (true);


--
-- Name: univ_map kapi_oku_ath; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku_ath ON public.univ_map FOR SELECT TO athunter_reader USING (true);


--
-- Name: universe_ms2 kapi_oku_ath; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku_ath ON public.universe_ms2 FOR SELECT TO athunter_reader USING (true);


--
-- Name: us_univ kapi_oku_ath; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku_ath ON public.us_univ FOR SELECT TO athunter_reader USING (true);


--
-- Name: us_universe kapi_oku_ath; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku_ath ON public.us_universe FOR SELECT TO athunter_reader USING (true);


--
-- Name: veri_log kapi_oku_ath; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku_ath ON public.veri_log FOR SELECT TO athunter_reader USING (true);


--
-- Name: veri_supheli kapi_oku_ath; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY kapi_oku_ath ON public.veri_supheli FOR SELECT TO athunter_reader USING (true);


--
-- Name: kazanc_8k; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.kazanc_8k ENABLE ROW LEVEL SECURITY;

--
-- Name: kazanc_bulten; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.kazanc_bulten ENABLE ROW LEVEL SECURITY;

--
-- Name: kazanc_bulten_8k; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.kazanc_bulten_8k ENABLE ROW LEVEL SECURITY;

--
-- Name: kazanc_bulten_istek; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.kazanc_bulten_istek ENABLE ROW LEVEL SECURITY;

--
-- Name: kazanc_bulten_sinif; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.kazanc_bulten_sinif ENABLE ROW LEVEL SECURITY;

--
-- Name: kazanc_bulten_sub; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.kazanc_bulten_sub ENABLE ROW LEVEL SECURITY;

--
-- Name: kazanc_istek; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.kazanc_istek ENABLE ROW LEVEL SECURITY;

--
-- Name: lm_sozluk; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.lm_sozluk ENABLE ROW LEVEL SECURITY;

--
-- Name: macro_series; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.macro_series ENABLE ROW LEVEL SECURITY;

--
-- Name: macro_series_info; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.macro_series_info ENABLE ROW LEVEL SECURITY;

--
-- Name: mevduat_stopaj; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.mevduat_stopaj ENABLE ROW LEVEL SECURITY;

--
-- Name: minute_bars; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.minute_bars ENABLE ROW LEVEL SECURITY;

--
-- Name: ms_exclude; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.ms_exclude ENABLE ROW LEVEL SECURITY;

--
-- Name: ms_exclude_y; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.ms_exclude_y ENABLE ROW LEVEL SECURITY;

--
-- Name: ms_manual_excl; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.ms_manual_excl ENABLE ROW LEVEL SECURITY;

--
-- Name: ms_members; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.ms_members ENABLE ROW LEVEL SECURITY;

--
-- Name: ms_review; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.ms_review ENABLE ROW LEVEL SECURITY;

--
-- Name: opsiyon_leaps; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.opsiyon_leaps ENABLE ROW LEVEL SECURITY;

--
-- Name: opsiyon_leaps_istek; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.opsiyon_leaps_istek ENABLE ROW LEVEL SECURITY;

--
-- Name: pcr_istek; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.pcr_istek ENABLE ROW LEVEL SECURITY;

--
-- Name: runner_settings; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.runner_settings ENABLE ROW LEVEL SECURITY;

--
-- Name: sec_public_float; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.sec_public_float ENABLE ROW LEVEL SECURITY;

--
-- Name: sec_public_float_durum; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.sec_public_float_durum ENABLE ROW LEVEL SECURITY;

--
-- Name: sec_public_float_istek; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.sec_public_float_istek ENABLE ROW LEVEL SECURITY;

--
-- Name: sh_actions; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.sh_actions ENABLE ROW LEVEL SECURITY;

--
-- Name: sh_daily_req; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.sh_daily_req ENABLE ROW LEVEL SECURITY;

--
-- Name: sh_daily_unmatched; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.sh_daily_unmatched ENABLE ROW LEVEL SECURITY;

--
-- Name: sh_ea; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.sh_ea ENABLE ROW LEVEL SECURITY;

--
-- Name: sh_flags; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.sh_flags ENABLE ROW LEVEL SECURITY;

--
-- Name: sh_fund; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.sh_fund ENABLE ROW LEVEL SECURITY;

--
-- Name: sh_jobs; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.sh_jobs ENABLE ROW LEVEL SECURITY;

--
-- Name: sh_mcap; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.sh_mcap ENABLE ROW LEVEL SECURITY;

--
-- Name: sh_q; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.sh_q ENABLE ROW LEVEL SECURITY;

--
-- Name: sh_raw; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.sh_raw ENABLE ROW LEVEL SECURITY;

--
-- Name: sh_sep; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.sh_sep ENABLE ROW LEVEL SECURITY;

--
-- Name: sh_sp500; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.sh_sp500 ENABLE ROW LEVEL SECURITY;

--
-- Name: sh_tickers; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.sh_tickers ENABLE ROW LEVEL SECURITY;

--
-- Name: sh_tickers2; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.sh_tickers2 ENABLE ROW LEVEL SECURITY;

--
-- Name: shares_history; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.shares_history ENABLE ROW LEVEL SECURITY;

--
-- Name: shares_history shares_history_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY shares_history_read ON public.shares_history FOR SELECT TO authenticated USING (true);


--
-- Name: shares_sec; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.shares_sec ENABLE ROW LEVEL SECURITY;

--
-- Name: sirket_bilgi; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.sirket_bilgi ENABLE ROW LEVEL SECURITY;

--
-- Name: sirket_bilgi_istek; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.sirket_bilgi_istek ENABLE ROW LEVEL SECURITY;

--
-- Name: sp500_match; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.sp500_match ENABLE ROW LEVEL SECURITY;

--
-- Name: sp500_periods; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.sp500_periods ENABLE ROW LEVEL SECURITY;

--
-- Name: sp_cik; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.sp_cik ENABLE ROW LEVEL SECURITY;

--
-- Name: stocknews_bos; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.stocknews_bos ENABLE ROW LEVEL SECURITY;

--
-- Name: stocknews_haber; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.stocknews_haber ENABLE ROW LEVEL SECURITY;

--
-- Name: stocknews_istek; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.stocknews_istek ENABLE ROW LEVEL SECURITY;

--
-- Name: symbol_stats; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.symbol_stats ENABLE ROW LEVEL SECURITY;

--
-- Name: symbols; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.symbols ENABLE ROW LEVEL SECURITY;

--
-- Name: tl_mevduat_endeks; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.tl_mevduat_endeks ENABLE ROW LEVEL SECURITY;

--
-- Name: tr_bedelsiz_duyuru; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.tr_bedelsiz_duyuru ENABLE ROW LEVEL SECURITY;

--
-- Name: tr_bedelsiz_getiri; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.tr_bedelsiz_getiri ENABLE ROW LEVEL SECURITY;

--
-- Name: tr_bedelsiz_kap_bildirim; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.tr_bedelsiz_kap_bildirim ENABLE ROW LEVEL SECURITY;

--
-- Name: tr_capinc; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.tr_capinc ENABLE ROW LEVEL SECURITY;

--
-- Name: tr_code_map; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.tr_code_map ENABLE ROW LEVEL SECURITY;

--
-- Name: tr_fetch; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.tr_fetch ENABLE ROW LEVEL SECURITY;

--
-- Name: tr_ff; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.tr_ff ENABLE ROW LEVEL SECURITY;

--
-- Name: tr_ff_m; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.tr_ff_m ENABLE ROW LEVEL SECURITY;

--
-- Name: tr_ff_q; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.tr_ff_q ENABLE ROW LEVEL SECURITY;

--
-- Name: tr_flags; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.tr_flags ENABLE ROW LEVEL SECURITY;

--
-- Name: tr_idx_anchor; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.tr_idx_anchor ENABLE ROW LEVEL SECURITY;

--
-- Name: tr_idx_anom; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.tr_idx_anom ENABLE ROW LEVEL SECURITY;

--
-- Name: tr_idx_chg; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.tr_idx_chg ENABLE ROW LEVEL SECURITY;

--
-- Name: tr_idx_intra; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.tr_idx_intra ENABLE ROW LEVEL SECURITY;

--
-- Name: tr_idx_mem; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.tr_idx_mem ENABLE ROW LEVEL SECURITY;

--
-- Name: tr_isy; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.tr_isy ENABLE ROW LEVEL SECURITY;

--
-- Name: tr_isy_q; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.tr_isy_q ENABLE ROW LEVEL SECURITY;

--
-- Name: tr_jumps; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.tr_jumps ENABLE ROW LEVEL SECURITY;

--
-- Name: tr_manip_excl; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.tr_manip_excl ENABLE ROW LEVEL SECURITY;

--
-- Name: tr_manip_excl2; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.tr_manip_excl2 ENABLE ROW LEVEL SECURITY;

--
-- Name: tr_master; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.tr_master ENABLE ROW LEVEL SECURITY;

--
-- Name: tr_pd_istek; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.tr_pd_istek ENABLE ROW LEVEL SECURITY;

--
-- Name: tr_raw; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.tr_raw ENABLE ROW LEVEL SECURITY;

--
-- Name: tr_untradable; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.tr_untradable ENABLE ROW LEVEL SECURITY;

--
-- Name: univ_cik; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.univ_cik ENABLE ROW LEVEL SECURITY;

--
-- Name: univ_map; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.univ_map ENABLE ROW LEVEL SECURITY;

--
-- Name: universe_ms2; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.universe_ms2 ENABLE ROW LEVEL SECURITY;

--
-- Name: us_univ; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.us_univ ENABLE ROW LEVEL SECURITY;

--
-- Name: us_universe; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.us_universe ENABLE ROW LEVEL SECURITY;

--
-- Name: veri_log; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.veri_log ENABLE ROW LEVEL SECURITY;

--
-- Name: veri_supheli; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.veri_supheli ENABLE ROW LEVEL SECURITY;

--
-- Name: vix_istek; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.vix_istek ENABLE ROW LEVEL SECURITY;

--
-- PostgreSQL database dump complete
--


