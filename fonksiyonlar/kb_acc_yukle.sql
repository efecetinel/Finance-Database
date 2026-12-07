CREATE OR REPLACE FUNCTION public.kb_acc_yukle(p text, p_asama integer)
 RETURNS jsonb
 LANGUAGE plpgsql
AS $function$
-- 'permaticker,cik,YYMMDD,accession;…' → accession'ı bilinen olaylar doğrudan index adımına
declare n int; n_var int; n_l int;
begin
  create temp table _a on commit drop as
  select split_part(x,',',1)::bigint pt, split_part(x,',',2)::bigint cik, to_date(split_part(x,',',3),'YYMMDD') d, split_part(x,',',4) acc
  from unnest(string_to_array(p, ';')) x where x <> '';
  select count(*) into n_l from _a;
  select count(*) into n_var from _a where exists (select 1 from kazanc_bulten b where b.accession = _a.acc and b.durum = 'tamam');
  insert into kazanc_bulten_istek(permaticker, d0d, cik, accession, asama, adim, url, durum, deneme)
  select distinct on (a.acc) a.pt, a.d, a.cik, a.acc, p_asama, 'index',
         'https://www.sec.gov/Archives/edgar/data/'||a.cik||'/'||replace(a.acc,'-','')||'/'||a.acc||'-index.htm', 'bekliyor', 0
  from _a a where not exists (select 1 from kazanc_bulten b where b.accession = a.acc and b.durum = 'tamam')
  order by a.acc, a.pt
  on conflict (permaticker, d0d) do nothing;
  get diagnostics n = row_count;
  return jsonb_build_object('liste', n_l, 'zaten_var', n_var, 'kuyruga', n);
end $function$;
