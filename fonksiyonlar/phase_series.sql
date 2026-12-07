CREATE OR REPLACE FUNCTION public.phase_series(p_symbol bigint, p_n integer DEFAULT 2, p_conf integer DEFAULT 2)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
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
end $function$;
