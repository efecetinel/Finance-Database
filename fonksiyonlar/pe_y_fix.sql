CREATE OR REPLACE FUNCTION public.pe_y_fix(y jsonb)
 RETURNS jsonb
 LANGUAGE sql
 IMMUTABLE
AS $function$
 select replace(replace(replace(replace(y::text,
  'Çeyrek bilanço açıklaması (SEC 8-K, madde 2.02).', 'Her takvim çeyreğinde ilk kazanç açıklaması (SEC 8-K veya 8-K/A, madde 2.02; ön sonuç açıklandıysa o).'),
  ' 8-K bulunmayan çeyrekler dışarıda.', ' SEC kaydı olmayan çeyreklerde Sharadar tarihi.'),
  ' Saati olmayan %2 olayda iki günden adet hacmi yüksek olan.', ''),
  'Eki 2026', 'Tem 2026')::jsonb $function$;
