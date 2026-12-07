CREATE OR REPLACE FUNCTION public.cons_series(p_symbol bigint, p_len integer DEFAULT 60, p_mult double precision DEFAULT 5, p_tests integer DEFAULT 2)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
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
end $function$;
