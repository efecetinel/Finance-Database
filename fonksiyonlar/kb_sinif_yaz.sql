CREATE OR REPLACE FUNCTION public.kb_sinif_yaz(p_limit integer DEFAULT 500)
 RETURNS jsonb
 LANGUAGE plpgsql
AS $function$
declare n int;
begin
  with b as (select b.accession, b.permaticker, b.d0d, b.metin from kazanc_bulten b
             where b.durum = 'tamam' and not exists (select 1 from kazanc_bulten_sinif s where s.accession = b.accession and s.guncelleme >= b.indirildi)
             order by b.d0d desc limit p_limit)
  insert into kazanc_bulten_sinif(accession, permaticker, d0d, guidance, guidance_tur, cumle, kar_eden, guncelleme)
  select b.accession, b.permaticker, b.d0d, c.o_guidance, c.o_tur, c.o_cumle,
         (select f.netinccmn > 0 from sh_fund f where f.permaticker = b.permaticker and f.date < b.d0d order by f.date desc limit 1), now()
  from b, lateral public.kb_sinif(b.metin) c
  on conflict (accession) do update set permaticker = excluded.permaticker, d0d = excluded.d0d, guidance = excluded.guidance, guidance_tur = excluded.guidance_tur,
    cumle = excluded.cumle, kar_eden = excluded.kar_eden, guncelleme = now();
  get diagnostics n = row_count;
  return jsonb_build_object('yazilan', n, 'kalan', (select count(*) from kazanc_bulten b where b.durum = 'tamam' and not exists (select 1 from kazanc_bulten_sinif s where s.accession = b.accession)));
end $function$;
