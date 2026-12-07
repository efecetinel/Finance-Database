CREATE OR REPLACE FUNCTION public.cuph_series(p_symbol bigint, p_maxh integer DEFAULT 12, p_vol double precision DEFAULT 1.4)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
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
end $function$;
