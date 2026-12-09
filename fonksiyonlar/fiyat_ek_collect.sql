CREATE OR REPLACE FUNCTION public.fiyat_ek_collect()
 RETURNS jsonb
 LANGUAGE plpgsql
AS $function$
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
end $function$;
