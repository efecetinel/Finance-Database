CREATE OR REPLACE FUNCTION public.pe_small_pages()
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
declare y jsonb;
begin
 select replace(replace(replace((result_table->'yontem')::text,'micro','small'),'Micro','Small'),'micro grubu','small grubu')::jsonb into y from strategies where id=144;
 insert into pe_pg_small(sn,j) values ('gap', pe_set_page('gap','small','En büyük gap %10','En küçük gap %10','Açılış gap''i','0. gün açılışı / önceki kapanış',
  'Bilanço günü yukarı gap''le açan small hisseleri gap büyüklüğüne göre sıralıyoruz. En büyük ve en küçük %10''u 60 gün tutup small ortalamasıyla karşılaştırıyoruz.', y, 'p'))
  on conflict (sn) do update set j=excluded.j, at=now();
 select replace(replace((result_table->'yontem')::text,'micro','small'),'Micro','Small')::jsonb into y from strategies where id=145;
 insert into pe_pg_small(sn,j) values ('rv20', pe_set_page('rv20','small','En yüksek RVOL %10','En düşük RVOL %10','RVOL','0. gün hacmi / son 20 gün ortalaması',
  'Bilançoya pozitif tepki veren small hisseleri bilanço günü hacmine (RVOL) göre sıralıyoruz. En yüksek ve en düşük %10''u 60 gün tutup small ortalamasıyla karşılaştırıyoruz.', y, 'x'))
  on conflict (sn) do update set j=excluded.j, at=now();
 insert into runner_settings(key,value) values ('pe_small_pages','ok '||now()) on conflict (key) do update set value=excluded.value;
 return 2; end $function$;
