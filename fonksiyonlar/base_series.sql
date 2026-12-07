CREATE OR REPLACE FUNCTION public.base_series(p_symbol bigint, p_minw integer DEFAULT 20, p_mult double precision DEFAULT 6, p_tests integer DEFAULT 2, p_drop double precision DEFAULT 3)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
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
end $function$;
