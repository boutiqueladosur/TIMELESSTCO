-- Import isolated V2 only; source: public API snapshot job 149636762419.
-- All products DRAFT, all categories inactive, no photo or publication.
-- TCO-007-LEO has null source category: assigned inactive review category.
-- Stock is a point-in-time snapshot and must be rechecked before publication.
begin;
lock table public.categories,public.products,public.product_images in share row exclusive mode;
do $$ begin
 if exists(select 1 from public.products) or exists(select 1 from public.categories) or exists(select 1 from public.product_images) then
  raise exception 'Target must be empty; do not overwrite catalog';
 end if;
end $$;
insert into public.categories(id,name,slug,is_active,sort_order) values
 ('6ff25208-5adf-47fe-ab69-fb8043d8c443','Carteras','carteras',false,0),
 ('00d6ec21-a065-463e-89a7-26e504dddc74','Bolsos','bolsos',false,1),
 ('461ec3bb-4ae2-4672-af84-f2519d277ea1','Mochilas','mochilas',false,2),
 (gen_random_uuid(),'Por revisar','por-revisar',false,3);
insert into public.products(id,sku,name,slug,description,price_clp,sale_price_clp,stock,is_featured,status,color,category_id) values
('08dd9c3f-1a03-4018-af70-776b3104b02f','TCO-006-CAF','Cartera hobo Esencia Urbana · Café','cartera-hobo-esencia-urbana-cafe','Esencia Urbana en café reúne una silueta hobo y detalles de hebillas. Su tono cálido acompaña combinaciones de otoño, denim y prendas en tonos naturales.',25990,19990,1,false,'draft','Café',(select id from public.categories where slug='carteras')),
('1c449152-a5ec-4bb3-9788-d2338bf0ab05','TCO-009-NEG','Cartera mochila Pulso Urbano · Negro','cartera-mochila-pulso-urbano-negro','Pulso Urbano en negro es una cartera tipo mochila con dos bolsillos de solapa. Su estética urbana y tono neutro combinan con denim, prendas deportivas y conjuntos casuales.',25990,19990,1,false,'draft','Negro',(select id from public.categories where slug='mochilas')),
('2856d071-b34f-4f33-8550-1222fa82fabc','TCO-003-NEG','Cartera con flecos Espíritu Boho · Negro','bolso-con-flecos-espiritu-boho-negro','Espíritu Boho en negro combina el movimiento de los flecos con un tono versátil. Una alternativa para acompañar prendas monocromáticas o dar contraste a conjuntos de colores claros.',25990,19990,1,false,'draft','Negro',(select id from public.categories where slug='carteras')),
('2f5a2586-65a2-462c-bb83-0c5199637454','TCO-005-CHO','Cartera Misterio Felino · Burdeo (chocolate)','cartera-misterio-felino-burdeo-chocolate','Misterio Felino en burdeo chocolate combina el animal print y el bolsillo frontal con una tonalidad cálida. Aporta textura visual a conjuntos de colores lisos.',22990,18990,1,false,'draft','Burdeo (chocolate)',(select id from public.categories where slug='carteras')),
('36a10d0c-5492-4c78-b2e9-dd0a8ba2cefc','TCO-001-BEI','Bolso hobo Silueta Retro · Beige','bolso-hobo-silueta-retro-beige','Silueta Retro en beige combina la silueta hobo con una tonalidad neutra. Una opción para completar conjuntos de lino, denim o prendas en tonos cálidos.',25990,19990,1,false,'draft','Beige',(select id from public.categories where slug='bolsos')),
('41d67770-4de5-4fca-a055-620874adf444','TCO-004-LEO','Cartera animal print Instinto Felino · Leopardo','cartera-animal-print-instinto-felino-leopardo','Instinto Felino destaca por su estampado de leopardo. Esta cartera animal print funciona como pieza protagonista en combinaciones con prendas lisas y tonos neutros.',22990,18990,1,false,'draft','Leopardo',(select id from public.categories where slug='carteras')),
('80cae2c2-4575-4125-ac19-e25500cfd7b1','TCO-001-OLI','Bolso hobo Silueta Retro · Verde oliva','bolso-hobo-silueta-retro-verde-oliva','Bolso hobo Silueta Retro en verde oliva, de silueta relajada e inspiración vintage. Su tonalidad combina con beige, negro y colores tierra, aportando personalidad a conjuntos cotidianos.',25990,19990,1,false,'draft','Verde oliva',(select id from public.categories where slug='bolsos')),
('87fe22ae-005b-4f4b-845d-6186a6729acf','TCO-007-LEO','Cartera Misterio Felino · Negro animal print','cartera-misterio-felino-negro-animal-print','Misterio Felino en negro animal print destaca por su estampado y bolsillo frontal. Una cartera de carácter urbano para combinar con prendas negras, blancas o grises.',22990,18990,1,false,'draft','Negro animal print',(select id from public.categories where slug='por-revisar')),
('a80e2f3d-84ba-433b-b91a-ddff8a07cfc7','TCO-003-CAM','Bolso con flecos Espíritu Boho · Camel','bolso-con-flecos-espiritu-boho-camel','Flecos y tono camel definen el estilo bohemio de Espíritu Boho. Este bolso para mujer combina con denim, blancos y colores tierra para conjuntos casuales de inspiración natural.',25990,19990,1,false,'draft','Camel',(select id from public.categories where slug='bolsos')),
('baaeee94-c196-45bf-b816-aa211e332d28','TCO-001-AZU','Bolso hobo Silueta Retro · Azul','bolso-hobo-silueta-retro-azul','Silueta Retro azul es un bolso hobo de líneas relajadas e inspiración vintage. Su color aporta un acento fresco a combinaciones con jeans, gris o blanco.',25990,19990,1,false,'draft','Azul',(select id from public.categories where slug='bolsos')),
('baff973e-736f-4b29-b6e4-e6a642b78f57','TCO-009-BUR','Cartera mochila Pulso Urbano · Burdeo','cartera-mochila-pulso-urbano-burdeo','Pulso Urbano en burdeo es una cartera tipo mochila con dos bolsillos de solapa. Su color aporta un acento cálido a conjuntos urbanos y casuales.',25990,19990,1,false,'draft','Burdeo',(select id from public.categories where slug='mochilas')),
('c5657ae2-973a-415c-b363-e24b17003d98','TCO-002-BUR','Cartera Borgoña Clásica · Burdeo','cartera-borgona-clasica-burdeo','Borgoña Clásica es una cartera de solapa en tono burdeo. Su estética clásica aporta un acento de color a conjuntos negros, crema o grises, tanto casuales como más arreglados.',22990,18990,1,false,'draft','Burdeo',(select id from public.categories where slug='carteras')),
('c60f2032-5c47-4e2e-91b5-50f52f390ce1','TCO-006-NEG','Cartera hobo Esencia Urbana · Negro','cartera-hobo-esencia-urbana-negro','Esencia Urbana negro combina el formato hobo y las hebillas con un color fácil de combinar. Una propuesta urbana para conjuntos monocromáticos o prendas de contraste.',25990,19990,1,false,'draft','Negro',(select id from public.categories where slug='carteras')),
('f15fe3ea-f773-4095-9065-0f1683b8f41b','TCO-008-CRE','Cartera hobo Esencia Urbana · Arena crema','cartera-hobo-esencia-urbana-arena-crema','Esencia Urbana en arena crema ofrece una silueta hobo con hebillas y un tono luminoso. Combina con neutros cálidos, blancos y denim en conjuntos cotidianos.',25990,19990,1,false,'draft','Arena crema',(select id from public.categories where slug='carteras'));
do $$ begin
 if (select count(*) from public.products where status='draft')<>14 or (select count(*) from public.categories where not is_active)<>4 then raise exception 'Import verification failed'; end if;
end $$;
commit;
