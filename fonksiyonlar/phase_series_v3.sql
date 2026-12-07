CREATE OR REPLACE FUNCTION public.phase_series_v3(p_symbol bigint, p_n integer DEFAULT 2)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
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
end $function$;
