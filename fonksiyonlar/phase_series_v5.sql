CREATE OR REPLACE FUNCTION public.phase_series_v5(p_symbol bigint, p_n integer DEFAULT 2, p_conf integer DEFAULT 2, p_thr double precision DEFAULT 0.01)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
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
end $function$;
