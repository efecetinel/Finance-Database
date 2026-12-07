CREATE OR REPLACE FUNCTION public.sh_gece_collect()
 RETURNS jsonb
 LANGUAGE plpgsql
 SET statement_timeout TO '0'
AS $function$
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
end $function$;
