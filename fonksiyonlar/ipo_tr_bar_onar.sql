CREATE OR REPLACE FUNCTION public.ipo_tr_bar_onar()
 RETURNS jsonb
 LANGUAGE plpgsql
AS $function$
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
end $function$;
