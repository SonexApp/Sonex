-- December community seed (owner request, Dec 1, 2026). Applied Dec 1 via the
-- Supabase SQL connector. Re-runnable: it removes its own previous rows first.
--
-- 8 demo collectors (5 Signature), each with Unsorted / For Sale / Wishlist and
-- a themed crate, 42 records (real MusicBrainz releases with Cover Art Archive
-- fronts), 40 follows (between them and toward rpyrs, calvin, jasmine, serayap),
-- 18 Discover posts of every user type across December (none by admin),
-- 57 RSVPs from other demo users, and 6 exchanges in every state (offer,
-- counter, accepted, declined, completed cash sale, completed swap) with their
-- messages and system artifacts.
--
-- Safety:
--  * The demo logins have NO password (nobody can sign in as them); emails use
--    the reserved example.com domain.
--  * Push triggers for RSVPs and messages are switched off inside this
--    transaction so the seed doesn't ping real phones, and back on at the end.
--  * Location privacy (SNX-27) runs as for app-made posts: crate drops,
--    scouting and collection sales keep their exact address private.
--  * Tags: users by id prefix 5eed0000- (auth 5eedaa00-), posts by
--    metadata.source = 'seed-dec01'.
--
-- Run it as one transaction (the Supabase SQL editor does; psql: -1).

begin;
alter table public.event_rsvps disable trigger event_rsvps_push;
alter table public.messages disable trigger messages_push;

create function pg_temp.c(u text, n text) returns uuid language sql immutable as $f$ select md5('seed-dec01-crate-'||u||'-'||n)::uuid $f$;
create function pg_temp.v(u text, t text) returns uuid language sql immutable as $f$ select md5('seed-dec01-vinyl-'||u||'-'||t)::uuid $f$;
create function pg_temp.u(un text) returns uuid language sql stable as $f$ select id from public.users where username = un $f$;

-- ── Clean out a previous run ──────────────────────────────────────────────
create temp table seed_users on commit drop as
  select id from public.users where id::text like '5eed0000-%';
delete from public.event_rsvps where user_id in (select id from seed_users)
   or event_id in (select id from public.discover_posts where metadata->>'source' = 'seed-dec01');
delete from public.discover_posts where metadata->>'source' = 'seed-dec01' or author_id in (select id from seed_users);
delete from public.artifacts where vinyl_entry_id in (select id from public.vinyl_entries where owner_id in (select id from seed_users));
delete from public.exchanges where seller_id in (select id from seed_users) or buyer_id in (select id from seed_users);
delete from public.friendships where requester_id in (select id from seed_users) or addressee_id in (select id from seed_users);
delete from public.vinyl_crates where crate_id in (select id from public.crates where owner_id in (select id from seed_users));
delete from public.vinyl_entries where owner_id in (select id from seed_users);
delete from public.crates where owner_id in (select id from seed_users);
delete from public.users where id in (select id from seed_users);
delete from auth.users where id::text like '5eedaa00-%';

-- ── Users: auth row WITHOUT a password + Sonex profile ───────────────────
insert into auth.users (instance_id, id, aud, role, email, email_confirmed_at, raw_app_meta_data, raw_user_meta_data, created_at, updated_at)
select '00000000-0000-0000-0000-000000000000', ('5eedaa00-0000-4000-8000-00000000000'||n)::uuid, 'authenticated', 'authenticated', 'seed+'||replace(un,'.','-')||'@example.com', now(), '{"provider":"email","providers":["email"]}', '{"seed":"seed-dec01"}', now() - make_interval(days => 30+n*7), now()
from (values (1,'marisol.grooves'),(2,'dj.okafor'),(3,'benji.crates'),(4,'nadia.spins'),(5,'lou.wax'),(6,'kiko.33rpm'),(7,'reggie.deepcuts'),(8,'ivy.needle')) x(n, un);
insert into public.users (id, user_id, username, display_name, bio, neighborhood, is_signature, terms_version, terms_accepted_at, created_at)
select ('5eed0000-0000-4000-8000-00000000000'||n)::uuid, ('5eedaa00-0000-4000-8000-00000000000'||n)::uuid, un, dn, bio, hood, sig, '2026-11-19', now(), now() - make_interval(days => 30+n*7)
from (values
 (1,'marisol.grooves','Marisol Vega','Salsa, soul and anything with horns. Hosting swaps in the Heights.','Jersey City Heights',true),
 (2,'dj.okafor','Theo Okafor','Afrobeat and funk DJ. Fridays on the decks, Sundays at the record store.','Downtown Jersey City',true),
 (3,'benji.crates','Benji Park','Weekend digger. Indie, rock, the occasional jazz rescue.','Hoboken',false),
 (4,'nadia.spins','Nadia Rahman','Runs a small listening club. Jazz first, then everything else.','Williamsburg',true),
 (5,'lou.wax','Lou Ferraro','Dad rock and classic soul. Ask me about my Steely Dan pressings.','Bayonne',false),
 (6,'kiko.33rpm','Kiko Tanaka','City pop, synths and pop records. Moving soon, selling a lot.','Astoria',true),
 (7,'reggie.deepcuts','Reggie Moore','Hip-hop heads and the samples behind them.','Harlem',false),
 (8,'ivy.needle','Ivy Chen','Ambient mornings, R&B nights. Downtown swap regular.','Paulus Hook',true)) x(n, un, dn, bio, hood, sig);

-- ── Crates ────────────────────────────────────────────────────────────────
insert into public.crates (id, owner_id, name, sort_order, for_sale) select pg_temp.c(un, n), pg_temp.u(un), n, so, fs from (values ('marisol.grooves','Unsorted',0,false), ('marisol.grooves','For Sale',1,true), ('marisol.grooves','Wishlist',2,false), ('marisol.grooves','Latin & Soul',3,false), ('dj.okafor','Unsorted',0,false), ('dj.okafor','For Sale',1,true), ('dj.okafor','Wishlist',2,false), ('dj.okafor','Friday Night Set',3,false), ('benji.crates','Unsorted',0,false), ('benji.crates','For Sale',1,true), ('benji.crates','Wishlist',2,false), ('benji.crates','Rock Rescues',3,false), ('nadia.spins','Unsorted',0,false), ('nadia.spins','For Sale',1,true), ('nadia.spins','Wishlist',2,false), ('nadia.spins','Jazz Club Picks',3,false), ('lou.wax','Unsorted',0,false), ('lou.wax','For Sale',1,true), ('lou.wax','Wishlist',2,false), ('lou.wax','Classics',3,false), ('kiko.33rpm','Unsorted',0,false), ('kiko.33rpm','For Sale',1,true), ('kiko.33rpm','Wishlist',2,false), ('kiko.33rpm','Pop Shelf',3,false), ('reggie.deepcuts','Unsorted',0,false), ('reggie.deepcuts','For Sale',1,true), ('reggie.deepcuts','Wishlist',2,false), ('reggie.deepcuts','Sample Sources',3,false), ('ivy.needle','Unsorted',0,false), ('ivy.needle','For Sale',1,true), ('ivy.needle','Wishlist',2,false), ('ivy.needle','Late Night R&B',3,false)) x(un, n, so, fs);

-- ── Records ───────────────────────────────────────────────────────────────
insert into public.vinyl_entries (id, owner_id, title, artist, label, year, format, media_grade, sleeve_grade, musicbrainz_release_id, cover_art_url, for_sale, asking_price, created_at)
select pg_temp.v(un, t), pg_temp.u(un), t, ar, lb, yr, 'Vinyl 12" Album', mg, sg, mb, cv, fs, pr, now() - make_interval(days => d) from (values
 ('marisol.grooves','Songs in the Key of Life','Stevie Wonder','Motown',1976,'VG+','VG','0131ea0f-c3af-471c-8274-a183a7ab5f0b','https://coverartarchive.org/release/0131ea0f-c3af-471c-8274-a183a7ab5f0b/front-500',false,null,1),
 ('marisol.grooves','Superfly','Curtis Mayfield','Curtom Records',1972,'VG+','VG+','1074e07a-1a20-4785-bf24-b29d04a26c93','https://coverartarchive.org/release/1074e07a-1a20-4785-bf24-b29d04a26c93/front-500',true,38,2),
 ('marisol.grooves','Back to Black','Amy Winehouse','Island Records Group',2006,'NM','NM','01742201-123e-4e31-a0bb-627c2f9e436d','https://coverartarchive.org/release/01742201-123e-4e31-a0bb-627c2f9e436d/front-500',true,30,3),
 ('marisol.grooves','The Miseducation of Lauryn Hill','Lauryn Hill','Ruffhouse Records',1998,'VG+','VG+','09621f2a-1213-46a5-b79b-d246aa70bc4f','https://coverartarchive.org/release/09621f2a-1213-46a5-b79b-d246aa70bc4f/front-500',false,null,4),
 ('marisol.grooves','21','Adele','Columbia',2011,'NM','VG+','c45e0e0e-48c9-4441-aac3-2f2b34202d3c','https://coverartarchive.org/release/d2032611-dbfd-4842-b358-dba59e4128ce/front',false,null,5),
 ('dj.okafor','Maggot Brain','Funkadelic','Westbound Records',1971,'VG','VG','04a73b9b-1219-4b9f-be49-8a974764d493','https://coverartarchive.org/release/04a73b9b-1219-4b9f-be49-8a974764d493/front-500',false,null,6),
 ('dj.okafor','Head Hunters','Herbie Hancock','Legacy',1973,'VG+','VG','1cbb3c2c-3c09-4423-8b18-fc8ba9e9e858','https://coverartarchive.org/release/1cbb3c2c-3c09-4423-8b18-fc8ba9e9e858/front-500',true,45,7),
 ('dj.okafor','Random Access Memories','Daft Punk','Columbia',2013,'NM','NM','158f94bf-d77f-4055-afa4-8fc7e0b2a004','https://coverartarchive.org/release/158f94bf-d77f-4055-afa4-8fc7e0b2a004/front-500',false,null,8),
 ('dj.okafor','Voodoo','D''Angelo','EMI',2000,'VG+','VG+','2998e139-adb2-4032-9f60-5ed9a73a6646','https://coverartarchive.org/release/2998e139-adb2-4032-9f60-5ed9a73a6646/front-500',true,55,9),
 ('dj.okafor','Remain in Light','Talking Heads','Sire Records',1980,'VG+','VG','0239a749-ac3b-4c12-9408-51dee543372d','https://coverartarchive.org/release/0239a749-ac3b-4c12-9408-51dee543372d/front-500',false,null,10),
 ('benji.crates','Currents','Tame Impala','Modular Recordings',2015,'NM','NM','031ecbde-35e1-4d3a-917f-f89f31aca1c9','https://coverartarchive.org/release/031ecbde-35e1-4d3a-917f-f89f31aca1c9/front-500',false,null,11),
 ('benji.crates','Led Zeppelin IV','Led Zeppelin','Atlantic',1971,'VG','VG','1541f75d-a7be-4f61-ba16-371c866a7052','https://coverartarchive.org/release/1541f75d-a7be-4f61-ba16-371c866a7052/front-500',true,60,12),
 ('benji.crates','NEVER ENOUGH','Turnstile','Roadrunner Records',2025,'M','M','6d034ec4-ae79-408f-9d66-e4fdb20f6e84','https://coverartarchive.org/release/6d034ec4-ae79-408f-9d66-e4fdb20f6e84/front',false,null,13),
 ('benji.crates','Appetite for Destruction','Guns N’ Roses','Geffen Records',1987,'VG+','VG','2c244bca-f6b0-408c-aa9c-0e3a693d8f5e','https://coverartarchive.org/release/7e1aaffd-3f00-4534-bddc-5ff88dc8600b/front',true,32,14),
 ('benji.crates','Toys in the Attic','Aerosmith','Columbia',2012,'VG','G+','c54636fc-0fc7-456a-b883-aeb7f06e77c0','https://coverartarchive.org/release/c54636fc-0fc7-456a-b883-aeb7f06e77c0/front',false,null,15),
 ('nadia.spins','Kind of Blue','Miles Davis','Fontana',1959,'NM','VG+','19f628e9-91a7-4037-b7ef-2889aabe9d02','https://coverartarchive.org/release/19f628e9-91a7-4037-b7ef-2889aabe9d02/front-500',false,null,16),
 ('nadia.spins','A Love Supreme','John Coltrane','impulse!',1965,'VG+','VG+','0b7255e0-a35a-3821-b13e-213388c2eac9','https://coverartarchive.org/release/0b7255e0-a35a-3821-b13e-213388c2eac9/front-500',false,null,17),
 ('nadia.spins','Blue Train','John Coltrane','Documents',2008,'NM','NM','1a8b1ea7-9a08-46f5-ae12-1fb7f6c21cc6','https://coverartarchive.org/release/1a8b1ea7-9a08-46f5-ae12-1fb7f6c21cc6/front-500',true,48,18),
 ('nadia.spins','Blonde','Frank Ocean','Boys Don’t Cry',2016,'NM','NM','08f54f68-7c89-4e22-8a0f-ac2b06e48568','https://coverartarchive.org/release/08f54f68-7c89-4e22-8a0f-ac2b06e48568/front-500',true,90,19),
 ('nadia.spins','LUX','ROSALÍA','Columbia',2025,'M','M','84ce1a94-6a9a-4108-b9bd-6886cc6fd87e','https://coverartarchive.org/release/1dc2a2d8-7155-4260-b765-acb8be02178f/43719970173-500.jpg',false,null,20),
 ('lou.wax','Aja','Steely Dan','MCA Records',1977,'NM','VG+','02d88d3e-8805-3e99-8fe7-e8708f74427d','https://coverartarchive.org/release/02d88d3e-8805-3e99-8fe7-e8708f74427d/front-500',true,42,21),
 ('lou.wax','Rumours','Fleetwood Mac','Warner Bros. Records',1977,'VG+','VG','02ac7ce7-4f21-4010-8210-e682085c58ab','https://coverartarchive.org/release/02ac7ce7-4f21-4010-8210-e682085c58ab/front-500',false,null,22),
 ('lou.wax','Abbey Road','The Beatles','Odeon',1969,'VG','VG','03437e02-835f-3a0a-a37c-48a36c2e852a','https://coverartarchive.org/release/03437e02-835f-3a0a-a37c-48a36c2e852a/front-500',false,null,23),
 ('lou.wax','The Dark Side of the Moon','Pink Floyd','Capitol Records',2003,'VG+','VG+','9a4df5ff-faa2-4e62-8542-dc7684e62bf2','https://coverartarchive.org/release/c888fbd9-0754-457a-92b1-1c8f6e8b2424/front',true,35,24),
 ('kiko.33rpm','Midnights','Taylor Swift','Republic Records',2022,'NM','NM','0d558759-dfd0-4642-b091-fb3608d55e05','https://coverartarchive.org/release/0d558759-dfd0-4642-b091-fb3608d55e05/front-500',true,28,25),
 ('kiko.33rpm','GUTS','Olivia Rodrigo','Geffen',2023,'NM','NM','8d488e2b-fc49-416f-ab4b-7ff55041e087','https://coverartarchive.org/release/2abfaed1-ce66-4aa1-acbd-e785105c80f5/38363097918-500.jpg',false,null,26),
 ('kiko.33rpm','Thriller','Michael Jackson','Epic',1982,'VG+','VG','0881a2b7-2be3-4dfd-94f0-b186069802bd','https://coverartarchive.org/release/0881a2b7-2be3-4dfd-94f0-b186069802bd/front-500',false,null,27),
 ('kiko.33rpm','Big Ideas','Remi Wolf','Island',2024,'M','M','73e462a3-17d9-40a2-854d-de0ede0cb9a5','https://coverartarchive.org/release/806cd1ce-4379-434a-9535-0208aa615ab9/39042510103-500.jpg',true,26,28),
 ('kiko.33rpm','SOS','SZA','Top Dawg Entertainment',2022,'NM','NM','07fc4a4b-28c7-45c6-a62b-5bfb1494ffaf','https://coverartarchive.org/release/07fc4a4b-28c7-45c6-a62b-5bfb1494ffaf/front-500',true,34,29),
 ('reggie.deepcuts','Illmatic','Nas','Columbia',1994,'VG+','VG','2bc3bbdb-a5de-4ad7-9bcc-46d6e20d62a8','https://coverartarchive.org/release/2bc3bbdb-a5de-4ad7-9bcc-46d6e20d62a8/front-500',false,null,30),
 ('reggie.deepcuts','To Pimp a Butterfly','Kendrick Lamar','Aftermath Entertainment',2015,'NM','NM','04944dc2-3736-45bc-b3b6-63fd42b86136','https://coverartarchive.org/release/04944dc2-3736-45bc-b3b6-63fd42b86136/front-500',true,52,31),
 ('reggie.deepcuts','Purple Rain','Prince',null,2020,'VG','VG','1e24029c-3449-457c-9e83-7a91991a847f','https://coverartarchive.org/release/1e24029c-3449-457c-9e83-7a91991a847f/front-500',false,null,32),
 ('reggie.deepcuts','Head Hunters','Herbie Hancock','Legacy',1973,'VG','G+','1cbb3c2c-3c09-4423-8b18-fc8ba9e9e858','https://coverartarchive.org/release/1cbb3c2c-3c09-4423-8b18-fc8ba9e9e858/front-500',false,null,33),
 ('ivy.needle','Blonde','Frank Ocean','Boys Don’t Cry',2016,'NM','NM','08f54f68-7c89-4e22-8a0f-ac2b06e48568','https://coverartarchive.org/release/08f54f68-7c89-4e22-8a0f-ac2b06e48568/front-500',false,null,34),
 ('ivy.needle','Voodoo','D''Angelo','EMI',2000,'VG+','VG+','2998e139-adb2-4032-9f60-5ed9a73a6646','https://coverartarchive.org/release/2998e139-adb2-4032-9f60-5ed9a73a6646/front-500',false,null,35),
 ('ivy.needle','Aja','Steely Dan','MCA Records',1977,'VG+','VG','02d88d3e-8805-3e99-8fe7-e8708f74427d','https://coverartarchive.org/release/02d88d3e-8805-3e99-8fe7-e8708f74427d/front-500',true,40,36),
 ('ivy.needle','Random Access Memories','Daft Punk','Columbia',2013,'NM','VG+','158f94bf-d77f-4055-afa4-8fc7e0b2a004','https://coverartarchive.org/release/158f94bf-d77f-4055-afa4-8fc7e0b2a004/front-500',false,null,37),
 ('ivy.needle','SOS','SZA','Top Dawg Entertainment',2022,'NM','NM','07fc4a4b-28c7-45c6-a62b-5bfb1494ffaf','https://coverartarchive.org/release/07fc4a4b-28c7-45c6-a62b-5bfb1494ffaf/front-500',false,null,38)
) x(un, t, ar, lb, yr, mg, sg, mb, cv, fs, pr, d);
insert into public.vinyl_crates (vinyl_id, crate_id) select pg_temp.v(un, t), pg_temp.c(un, c) from (values ('marisol.grooves','Songs in the Key of Life','Latin & Soul'), ('marisol.grooves','Superfly','Latin & Soul'), ('marisol.grooves','Superfly','For Sale'), ('marisol.grooves','Back to Black','For Sale'), ('marisol.grooves','The Miseducation of Lauryn Hill','Latin & Soul'), ('marisol.grooves','21','Unsorted'), ('dj.okafor','Maggot Brain','Friday Night Set'), ('dj.okafor','Head Hunters','Friday Night Set'), ('dj.okafor','Head Hunters','For Sale'), ('dj.okafor','Random Access Memories','Friday Night Set'), ('dj.okafor','Voodoo','For Sale'), ('dj.okafor','Remain in Light','Friday Night Set'), ('benji.crates','Currents','Rock Rescues'), ('benji.crates','Led Zeppelin IV','Rock Rescues'), ('benji.crates','Led Zeppelin IV','For Sale'), ('benji.crates','NEVER ENOUGH','Rock Rescues'), ('benji.crates','Appetite for Destruction','For Sale'), ('benji.crates','Toys in the Attic','Unsorted'), ('nadia.spins','Kind of Blue','Jazz Club Picks'), ('nadia.spins','A Love Supreme','Jazz Club Picks'), ('nadia.spins','Blue Train','Jazz Club Picks'), ('nadia.spins','Blue Train','For Sale'), ('nadia.spins','Blonde','For Sale'), ('nadia.spins','LUX','Unsorted'), ('lou.wax','Aja','Classics'), ('lou.wax','Aja','For Sale'), ('lou.wax','Rumours','Classics'), ('lou.wax','Abbey Road','Classics'), ('lou.wax','The Dark Side of the Moon','For Sale'), ('kiko.33rpm','Midnights','Pop Shelf'), ('kiko.33rpm','Midnights','For Sale'), ('kiko.33rpm','GUTS','Pop Shelf'), ('kiko.33rpm','Thriller','Pop Shelf'), ('kiko.33rpm','Big Ideas','For Sale'), ('kiko.33rpm','SOS','Pop Shelf'), ('kiko.33rpm','SOS','For Sale'), ('reggie.deepcuts','Illmatic','Sample Sources'), ('reggie.deepcuts','To Pimp a Butterfly','Sample Sources'), ('reggie.deepcuts','To Pimp a Butterfly','For Sale'), ('reggie.deepcuts','Purple Rain','Sample Sources'), ('reggie.deepcuts','Head Hunters','Unsorted'), ('ivy.needle','Blonde','Late Night R&B'), ('ivy.needle','Voodoo','Late Night R&B'), ('ivy.needle','Aja','For Sale'), ('ivy.needle','Random Access Memories','Late Night R&B'), ('ivy.needle','SOS','Unsorted')) x(un, t, c);
-- Wishlist albums
insert into public.vinyl_entries (id, owner_id, title, artist, label, year, musicbrainz_release_id, cover_art_url)
select pg_temp.v(un, 'wish-'||t), pg_temp.u(un), t, ar, lb, yr, mb, cv from (values
 ('kiko.33rpm','Remain in Light','Talking Heads','Sire Records',1980,'0239a749-ac3b-4c12-9408-51dee543372d','https://coverartarchive.org/release/0239a749-ac3b-4c12-9408-51dee543372d/front-500'),
 ('reggie.deepcuts','Maggot Brain','Funkadelic','Westbound Records',1971,'04a73b9b-1219-4b9f-be49-8a974764d493','https://coverartarchive.org/release/04a73b9b-1219-4b9f-be49-8a974764d493/front-500'),
 ('nadia.spins','Head Hunters','Herbie Hancock','Legacy',1973,'1cbb3c2c-3c09-4423-8b18-fc8ba9e9e858','https://coverartarchive.org/release/1cbb3c2c-3c09-4423-8b18-fc8ba9e9e858/front-500'),
 ('ivy.needle','Purple Rain','Prince',null,2020,'1e24029c-3449-457c-9e83-7a91991a847f','https://coverartarchive.org/release/1e24029c-3449-457c-9e83-7a91991a847f/front-500'),
 ('benji.crates','Kind of Blue','Miles Davis','Fontana',1959,'19f628e9-91a7-4037-b7ef-2889aabe9d02','https://coverartarchive.org/release/19f628e9-91a7-4037-b7ef-2889aabe9d02/front-500')
) x(un, t, ar, lb, yr, mb, cv);
insert into public.vinyl_crates (vinyl_id, crate_id) select pg_temp.v(un, 'wish-'||t), pg_temp.c(un, 'Wishlist') from (values ('kiko.33rpm','Remain in Light'), ('reggie.deepcuts','Maggot Brain'), ('nadia.spins','Head Hunters'), ('ivy.needle','Purple Rain'), ('benji.crates','Kind of Blue')) x(un, t);

-- ── Follows (requester follows addressee) ─────────────────────────────────
insert into public.friendships (requester_id, addressee_id, status, created_at) select r::uuid, a::uuid, 'following', now() - make_interval(days => d) from (values ('5eed0000-0000-4000-8000-000000000001','5eed0000-0000-4000-8000-000000000002',6), ('5eed0000-0000-4000-8000-000000000001','5eed0000-0000-4000-8000-000000000003',7), ('5eed0000-0000-4000-8000-000000000001','5eed0000-0000-4000-8000-000000000005',9), ('5eed0000-0000-4000-8000-000000000001','788f0cee-f4cc-4c61-8d59-aa4ce79675fb',3), ('5eed0000-0000-4000-8000-000000000001','7d177445-7a30-43a0-a659-59532b976082',6), ('5eed0000-0000-4000-8000-000000000002','2d9fc843-2397-45b5-81a4-3071e1883c51',1), ('5eed0000-0000-4000-8000-000000000002','5eed0000-0000-4000-8000-000000000003',8), ('5eed0000-0000-4000-8000-000000000002','5eed0000-0000-4000-8000-000000000004',9), ('5eed0000-0000-4000-8000-000000000002','5eed0000-0000-4000-8000-000000000006',11), ('5eed0000-0000-4000-8000-000000000002','b1a9f973-b2b0-457f-84e7-e182cf9f4fa7',2), ('5eed0000-0000-4000-8000-000000000003','5eed0000-0000-4000-8000-000000000004',10), ('5eed0000-0000-4000-8000-000000000003','5eed0000-0000-4000-8000-000000000005',11), ('5eed0000-0000-4000-8000-000000000003','5eed0000-0000-4000-8000-000000000007',13), ('5eed0000-0000-4000-8000-000000000003','788f0cee-f4cc-4c61-8d59-aa4ce79675fb',5), ('5eed0000-0000-4000-8000-000000000003','7d177445-7a30-43a0-a659-59532b976082',8), ('5eed0000-0000-4000-8000-000000000004','2d9fc843-2397-45b5-81a4-3071e1883c51',3), ('5eed0000-0000-4000-8000-000000000004','5eed0000-0000-4000-8000-000000000005',12), ('5eed0000-0000-4000-8000-000000000004','5eed0000-0000-4000-8000-000000000006',13), ('5eed0000-0000-4000-8000-000000000004','5eed0000-0000-4000-8000-000000000008',15), ('5eed0000-0000-4000-8000-000000000004','b1a9f973-b2b0-457f-84e7-e182cf9f4fa7',4), ('5eed0000-0000-4000-8000-000000000005','5eed0000-0000-4000-8000-000000000001',9), ('5eed0000-0000-4000-8000-000000000005','5eed0000-0000-4000-8000-000000000006',14), ('5eed0000-0000-4000-8000-000000000005','5eed0000-0000-4000-8000-000000000007',15), ('5eed0000-0000-4000-8000-000000000005','788f0cee-f4cc-4c61-8d59-aa4ce79675fb',7), ('5eed0000-0000-4000-8000-000000000005','7d177445-7a30-43a0-a659-59532b976082',10), ('5eed0000-0000-4000-8000-000000000006','2d9fc843-2397-45b5-81a4-3071e1883c51',5), ('5eed0000-0000-4000-8000-000000000006','5eed0000-0000-4000-8000-000000000002',11), ('5eed0000-0000-4000-8000-000000000006','5eed0000-0000-4000-8000-000000000007',16), ('5eed0000-0000-4000-8000-000000000006','5eed0000-0000-4000-8000-000000000008',17), ('5eed0000-0000-4000-8000-000000000006','b1a9f973-b2b0-457f-84e7-e182cf9f4fa7',6), ('5eed0000-0000-4000-8000-000000000007','5eed0000-0000-4000-8000-000000000001',11), ('5eed0000-0000-4000-8000-000000000007','5eed0000-0000-4000-8000-000000000003',13), ('5eed0000-0000-4000-8000-000000000007','5eed0000-0000-4000-8000-000000000008',18), ('5eed0000-0000-4000-8000-000000000007','788f0cee-f4cc-4c61-8d59-aa4ce79675fb',9), ('5eed0000-0000-4000-8000-000000000007','7d177445-7a30-43a0-a659-59532b976082',12), ('5eed0000-0000-4000-8000-000000000008','2d9fc843-2397-45b5-81a4-3071e1883c51',7), ('5eed0000-0000-4000-8000-000000000008','5eed0000-0000-4000-8000-000000000001',12), ('5eed0000-0000-4000-8000-000000000008','5eed0000-0000-4000-8000-000000000002',13), ('5eed0000-0000-4000-8000-000000000008','5eed0000-0000-4000-8000-000000000004',15), ('5eed0000-0000-4000-8000-000000000008','b1a9f973-b2b0-457f-84e7-e182cf9f4fa7',8)) x(r, a, d);

-- ── Discover posts across December (times are New York time) ──────────────
insert into public.discover_posts (author_id, type, title, description, address, latitude, longitude, metadata, active, starts_at, expires_at, crate_id, record_id)
select pg_temp.u(au), ty, ti, de, ad, la, lo,
       jsonb_build_object('source','seed-dec01','key',k) || case when cr is null then '{}'::jsonb else jsonb_build_object('crate_id', pg_temp.c(au, cr)) end,
       true, (st || ' America/New_York')::timestamptz, (en || ' America/New_York')::timestamptz,
       case when cr is null then null else pg_temp.c(au, cr) end,
       case when rec is null then null else pg_temp.v(au, rec) end
from (values
 ('marisol.grooves','record_swap','Heights Holiday Swap Meet','Bring 5, leave with 5. Hot cider for anyone who brings soul or salsa.','Riverview-Fisk Park, Jersey City, NJ',40.7445,-74.0485,'2026-12-06 12:00','2026-12-06 16:00','Latin & Soul',null,'swap1'),
 ('dj.okafor','dj_set','Soul Fridays: Holiday Edition','All-vinyl funk, Afrobeat and soul. Requests welcome.','Grove St PATH Plaza, Jersey City, NJ',40.7196,-74.0431,'2026-12-05 21:00','2026-12-06 00:00','Friday Night Set',null,'dj1'),
 ('kiko.33rpm','collection_sale','Moving Sale: 200+ LPs','Moving out of Astoria. City pop, synth-pop and pop, everything priced. The address shows when the sale starts.','31-14 23rd St, Astoria, NY',40.7652,-73.9295,'2026-12-07 10:00','2026-12-07 15:00',null,null,'sale1'),
 ('nadia.spins','event','Listening Club: Kind of Blue','Side A, side B, then we talk. Bring a jazz record you love for the open table.','McCarren Park, Brooklyn, NY',40.7206,-73.9516,'2026-12-09 19:00','2026-12-09 21:30',null,'Kind of Blue','event1'),
 ('kiko.33rpm','event','City Pop Night','A night of Japanese city pop and the records it sampled. Dress code: neon.','Astoria Park, Astoria, NY',40.779,-73.922,'2026-12-12 20:00','2026-12-12 23:30',null,'Midnights','event2'),
 ('benji.crates','dj_set','Hoboken Holiday Grooves','Indie and classic rock on the pier, weather permitting.','Pier A Park, Hoboken, NJ',40.7366,-74.0277,'2026-12-13 15:00','2026-12-13 18:00','Rock Rescues',null,'dj2'),
 ('nadia.spins','record_swap','Williamsburg Stoop Swap','Jazz, soul and anything that grooves. Tables out front, hot coffee inside.','Bedford Ave & N 7th St, Brooklyn, NY',40.7187,-73.9575,'2026-12-14 11:00','2026-12-14 15:00','Jazz Club Picks',null,'swap2'),
 ('dj.okafor','dj_set','Afrobeat Brunch Set','Fela to Burna, two hours, all wax.','Exchange Place Plaza, Jersey City, NJ',40.7163,-74.033,'2026-12-19 12:00','2026-12-19 14:00','Friday Night Set',null,'dj3'),
 ('ivy.needle','record_swap','Downtown Swap & Cocoa','R&B, ambient and neo-soul swap. Cocoa''s on me.','Van Vorst Park, Jersey City, NJ',40.7177,-74.0479,'2026-12-20 13:00','2026-12-20 17:00','Late Night R&B',null,'swap3'),
 ('ivy.needle','event','Winter Solstice Listening Party','The longest night, the slowest records. Ambient and quiet-storm R&B by candlelight.','Jersey City Free Public Library, 472 Jersey Ave, Jersey City, NJ',40.7208,-74.0478,'2026-12-21 19:00','2026-12-21 23:00',null,'Voodoo','event3'),
 ('reggie.deepcuts','dj_set','Deep Cuts in Harlem','Hip-hop classics and the soul and jazz records they sampled, back to back.','Marcus Garvey Park, New York, NY',40.8045,-73.944,'2026-12-27 20:00','2026-12-27 23:00','Sample Sources',null,'dj4'),
 ('dj.okafor','collection_sale','Year-End Crate Clear-Out','Clearing duplicates before the new year. Funk, Afrobeat and jazz, $5 to $40.','121 Grand St, Jersey City, NJ',40.7165,-74.042,'2026-12-28 11:00','2026-12-28 16:00',null,null,'sale2'),
 ('marisol.grooves','event','New Year''s Eve Vinyl Countdown','Last records of 2026, first records of 2027. Bring one song to play at midnight.','Hamilton Park, Jersey City, NJ',40.7276,-74.0449,'2026-12-31 21:00','2027-01-01 01:00',null,'Songs in the Key of Life','event4')
) x(au, ty, ti, de, ad, la, lo, st, en, cr, rec, k);

-- Crate drops (live for a few hours from now) and scouting (a few days)
insert into public.discover_posts (author_id, type, title, description, address, latitude, longitude, metadata, active, expires_at, crate_id, record_id)
select pg_temp.u(au), ty, ti, de, ad, la, lo,
       jsonb_build_object('source','seed-dec01','key',k,'crate_id',pg_temp.c(au,'For Sale')), true, now() + life::interval,
       pg_temp.c(au,'For Sale'), case when rec is null then null else pg_temp.v(au, 'wish-'||rec) end
from (values
 ('lou.wax','crate_drop','Lou''s Crate Drop','Steely Dan, Floyd and friends. Come dig.','Bayonne Park, Bayonne, NJ',40.6699,-74.109,'5 hours',null,'drop1'),
 ('benji.crates','crate_drop','Benji''s Crate Drop','Rock rescues, priced to move. First come, first served.','Church Square Park, Hoboken, NJ',40.7425,-74.031,'3 hours',null,'drop2'),
 ('kiko.33rpm','scouting','Looking for Remain in Light','Original Sire pressing preferred. Can trade from my For Sale crate.','Ditmars Blvd & 31st St, Astoria, NY',40.7752,-73.912,'4 days','Remain in Light','scout1'),
 ('reggie.deepcuts','scouting','Looking for Maggot Brain','Need it for a sample night. Any decent pressing.','W 125th St & Lenox Ave, New York, NY',40.8081,-73.9454,'6 days','Maggot Brain','scout2')
) x(au, ty, ti, de, ad, la, lo, life, rec, k);

-- ── RSVPs from other demo users ───────────────────────────────────────────
insert into public.event_rsvps (event_id, user_id, status) select p.id, x.u::uuid, x.s from (values ('swap1','5eed0000-0000-4000-8000-000000000002','going'), ('swap1','5eed0000-0000-4000-8000-000000000003','going'), ('swap1','5eed0000-0000-4000-8000-000000000004','interested'), ('dj1','5eed0000-0000-4000-8000-000000000005','going'), ('dj1','5eed0000-0000-4000-8000-000000000006','interested'), ('dj1','5eed0000-0000-4000-8000-000000000007','going'), ('dj1','5eed0000-0000-4000-8000-000000000008','going'), ('sale1','5eed0000-0000-4000-8000-000000000008','interested'), ('sale1','5eed0000-0000-4000-8000-000000000001','going'), ('sale1','5eed0000-0000-4000-8000-000000000002','going'), ('sale1','5eed0000-0000-4000-8000-000000000003','interested'), ('sale1','5eed0000-0000-4000-8000-000000000004','going'), ('event1','5eed0000-0000-4000-8000-000000000003','going'), ('event1','5eed0000-0000-4000-8000-000000000005','going'), ('event1','5eed0000-0000-4000-8000-000000000006','interested'), ('event1','5eed0000-0000-4000-8000-000000000007','going'), ('event1','5eed0000-0000-4000-8000-000000000008','going'), ('event1','5eed0000-0000-4000-8000-000000000001','interested'), ('event2','5eed0000-0000-4000-8000-000000000007','going'), ('event2','5eed0000-0000-4000-8000-000000000008','interested'), ('event2','5eed0000-0000-4000-8000-000000000001','going'), ('dj2','5eed0000-0000-4000-8000-000000000002','interested'), ('dj2','5eed0000-0000-4000-8000-000000000004','going'), ('dj2','5eed0000-0000-4000-8000-000000000005','going'), ('dj2','5eed0000-0000-4000-8000-000000000006','interested'), ('swap2','5eed0000-0000-4000-8000-000000000006','going'), ('swap2','5eed0000-0000-4000-8000-000000000007','going'), ('swap2','5eed0000-0000-4000-8000-000000000008','interested'), ('swap2','5eed0000-0000-4000-8000-000000000001','going'), ('swap2','5eed0000-0000-4000-8000-000000000002','going'), ('dj3','5eed0000-0000-4000-8000-000000000001','going'), ('dj3','5eed0000-0000-4000-8000-000000000003','interested'), ('dj3','5eed0000-0000-4000-8000-000000000004','going'), ('dj3','5eed0000-0000-4000-8000-000000000005','going'), ('dj3','5eed0000-0000-4000-8000-000000000006','interested'), ('dj3','5eed0000-0000-4000-8000-000000000007','going'), ('swap3','5eed0000-0000-4000-8000-000000000004','interested'), ('swap3','5eed0000-0000-4000-8000-000000000005','going'), ('swap3','5eed0000-0000-4000-8000-000000000006','going'), ('event3','5eed0000-0000-4000-8000-000000000007','going'), ('event3','5eed0000-0000-4000-8000-000000000001','going'), ('event3','5eed0000-0000-4000-8000-000000000002','interested'), ('event3','5eed0000-0000-4000-8000-000000000003','going'), ('dj4','5eed0000-0000-4000-8000-000000000003','going'), ('dj4','5eed0000-0000-4000-8000-000000000004','interested'), ('dj4','5eed0000-0000-4000-8000-000000000005','going'), ('dj4','5eed0000-0000-4000-8000-000000000006','going'), ('dj4','5eed0000-0000-4000-8000-000000000008','interested'), ('sale2','5eed0000-0000-4000-8000-000000000007','interested'), ('sale2','5eed0000-0000-4000-8000-000000000008','going'), ('sale2','5eed0000-0000-4000-8000-000000000001','going'), ('sale2','5eed0000-0000-4000-8000-000000000003','interested'), ('sale2','5eed0000-0000-4000-8000-000000000004','going'), ('sale2','5eed0000-0000-4000-8000-000000000005','going'), ('event4','5eed0000-0000-4000-8000-000000000003','going'), ('event4','5eed0000-0000-4000-8000-000000000004','going'), ('event4','5eed0000-0000-4000-8000-000000000005','interested')) x(k, u, s) join public.discover_posts p on p.metadata->>'key' = x.k and p.metadata->>'source' = 'seed-dec01' on conflict do nothing;

-- ── Exchanges: completed sale + swap move their records first ─────────────
update public.vinyl_entries set owner_id = pg_temp.u('marisol.grooves'), for_sale = false, asking_price = null where id = pg_temp.v('kiko.33rpm','Thriller');
update public.vinyl_entries set owner_id = pg_temp.u('reggie.deepcuts') where id = pg_temp.v('ivy.needle','SOS');
update public.vinyl_entries set owner_id = pg_temp.u('ivy.needle') where id = pg_temp.v('reggie.deepcuts','Purple Rain');
delete from public.vinyl_crates where vinyl_id in (pg_temp.v('kiko.33rpm','Thriller'), pg_temp.v('ivy.needle','SOS'), pg_temp.v('reggie.deepcuts','Purple Rain'));
insert into public.vinyl_crates (vinyl_id, crate_id) values (pg_temp.v('kiko.33rpm','Thriller'), pg_temp.c('marisol.grooves','Unsorted')), (pg_temp.v('ivy.needle','SOS'), pg_temp.c('reggie.deepcuts','Unsorted')), (pg_temp.v('reggie.deepcuts','Purple Rain'), pg_temp.c('ivy.needle','Unsorted'));
delete from public.vinyl_entries where id = pg_temp.v('ivy.needle','wish-Purple Rain');

insert into public.exchanges (id, seller_id, buyer_id, selling_id, buying_id, offer_amt, status, last_actor_id, updated_by, updated_at, kind, completed_at, exchange_kind, final_cash_amount)
select md5('seed-dec01-ex-'||k)::uuid, pg_temp.u(se), pg_temp.u(bu), pg_temp.v(se, sl), case when by is null then null else pg_temp.v(bu, by) end, amt, st, pg_temp.u(la), pg_temp.u(la), now() - make_interval(days => d), 'offer',
       case when st = 'completed' then now() - make_interval(days => d) end, ek, case when st = 'completed' then coalesce(amt, 0) end
from (values
 ('offer1','ivy.needle','reggie.deepcuts','Aja',null,35::numeric,'offer','reggie.deepcuts',1,null),
 ('counter1','nadia.spins','benji.crates','Blonde','Currents',10,'counter','nadia.spins',2,null),
 ('accepted1','dj.okafor','lou.wax','Head Hunters',null,45,'accepted','dj.okafor',3,null),
 ('declined1','kiko.33rpm','benji.crates','Midnights',null,12,'rejected','kiko.33rpm',5,null),
 ('sale1','kiko.33rpm','marisol.grooves','Thriller',null,28,'completed','marisol.grooves',4,'cash_sale'),
 ('swap1','ivy.needle','reggie.deepcuts','SOS','Purple Rain',null,'completed','reggie.deepcuts',9,'swap')
) x(k, se, bu, sl, by, amt, st, la, d, ek);

insert into public.messages (exchange_id, sender_id, reciever_id, body, is_system, created_at)
select md5('seed-dec01-ex-'||k)::uuid, pg_temp.u(fr), pg_temp.u(tu), body, sys, now() - make_interval(days => d) + make_interval(mins => m)
from (values
 ('offer1','reggie.deepcuts','ivy.needle','Offered $35.00 cash',true,1,0),
 ('offer1','reggie.deepcuts','ivy.needle','Hey Ivy, would you take $35 for the Aja? I can meet downtown this weekend.',false,1,17),
 ('counter1','benji.crates','nadia.spins','Offered a record',true,2,0),
 ('counter1','benji.crates','nadia.spins','Would you trade Blonde for my Currents (NM)?',false,2,17),
 ('counter1','nadia.spins','benji.crates','Countered: a record + $10.00 cash',true,2,34),
 ('counter1','nadia.spins','benji.crates','Love Currents, but Blonde is a hard one to find. Add $10 and it''s yours.',false,2,51),
 ('accepted1','lou.wax','dj.okafor','Offered $45.00 cash',true,3,0),
 ('accepted1','lou.wax','dj.okafor','Full asking for Head Hunters. Can I grab it at Soul Fridays?',false,3,17),
 ('accepted1','dj.okafor','lou.wax','Accepted! Meet up to complete the exchange.',true,3,34),
 ('accepted1','dj.okafor','lou.wax','Deal. Find me by the decks around 10.',false,3,51),
 ('declined1','benji.crates','kiko.33rpm','Offered $12.00 cash',true,5,0),
 ('declined1','kiko.33rpm','benji.crates','Declined',true,5,17),
 ('sale1','marisol.grooves','kiko.33rpm','Offered $28.00 cash',true,4,0),
 ('sale1','kiko.33rpm','marisol.grooves','Accepted! Meet up to complete the exchange.',true,4,17),
 ('sale1','marisol.grooves','kiko.33rpm','Exchange complete — records moved to each owner''s Unsorted crate',true,4,34),
 ('swap1','reggie.deepcuts','ivy.needle','Offered a record',true,9,0),
 ('swap1','reggie.deepcuts','ivy.needle','My Purple Rain for your SOS? Straight swap.',false,9,17),
 ('swap1','ivy.needle','reggie.deepcuts','Accepted! Meet up to complete the exchange.',true,9,34),
 ('swap1','reggie.deepcuts','ivy.needle','Exchange complete — records moved to each owner''s Unsorted crate',true,9,51)
) x(k, fr, tu, body, sys, d, m);

insert into public.artifacts (vinyl_entry_id, kind, title, body, metadata, created_at)
select pg_temp.v(ow, t), 'system', 'Exchanged', '@'||fr||' → @'||tu||case when cash > 0 then ' · $'||to_char(cash,'FM999990.00') else '' end,
       jsonb_build_object('exchange_id', md5('seed-dec01-ex-'||k)::uuid, 'from_user', fr, 'to_user', tu, 'cash_amount', cash, 'exchange_kind', ek), now() - make_interval(days => d)
from (values
 ('kiko.33rpm','Thriller','kiko.33rpm','marisol.grooves',28::numeric,'sale1','cash_sale',4),
 ('ivy.needle','SOS','ivy.needle','reggie.deepcuts',0,'swap1','swap',9),
 ('reggie.deepcuts','Purple Rain','reggie.deepcuts','ivy.needle',0,'swap1','swap',9)
) x(ow, t, fr, tu, cash, k, ek, d);

alter table public.event_rsvps enable trigger event_rsvps_push;
alter table public.messages enable trigger messages_push;
commit;
