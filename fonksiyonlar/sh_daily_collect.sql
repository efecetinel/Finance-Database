CREATE OR REPLACE FUNCTION public.sh_daily_collect()
 RETURNS jsonb
 LANGUAGE plpgsql
 SET statement_timeout TO '0'
AS $function$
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
end $function$;
