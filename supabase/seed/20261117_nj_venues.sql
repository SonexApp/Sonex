-- New Jersey vinyl venues as permanent ("static") Discover posts.
-- Source: new_jersey_music_venues.csv (Nov 17, 2026) · 84 rows:
--   60 record_store · 16 listening_bar (Listening Space) · 8 dancing_bar
--
-- • author_id  484ef607-271b-4677-984d-dfb6e1156209 (same as the existing venues)
-- • expires_at NULL — permanent venues never expire
-- • image_url  NULL — explicit (the column default is the text 'null')
-- • metadata   {"source": "nj-venues-2026-11"} — find or undo this batch:
--                delete from public.discover_posts where metadata->>'source' = 'nj-venues-2026-11';
-- • Coordinates: Apple geocoder. Corrected by hand after review:
--     Station 1 Books & Vinyl  (first match was Ridgefield Park)
--     Fat Taco                 (first match was Weehawken)
--     Wild Moose Saloon        (address matched Manhattan; Apple Maps lists the bar at
--                               30 Newark St, Hoboken — coordinates use that corner,
--                               address text kept as given)
-- • active = false for 13 rows the source marks as unconfirmed leads (hidden in
--   the app until confirmed):
--     Another Man's Treasure
--     Curi-Oddities
--     Forever Vinyl
--     Mono Mono Records
--     The Record Vault
--     SOMA Sounds
--     BackSpin Records
--     Creepella's Posh Pit / Dizzy Edge Records
--     Panoply Books
--     Keyport Music Center
--     The Metal Music Stop
--     The Place for Vintage Music and Antiques
--     Clement's Place
--
-- Safe to re-run: rows already present (same title, type and address) are skipped.

begin;

insert into public.discover_posts
  (author_id, type, title, description, address, latitude, longitude,
   active, expires_at, image_url, metadata)
select
  '484ef607-271b-4677-984d-dfb6e1156209'::uuid, v.type, v.title, v.description, v.address,
  v.latitude, v.longitude, v.active, null, null, '{"source": "nj-venues-2026-11"}'::jsonb
from (values
  ('Princeton Record Exchange', 'record_store', 'Established destination shop since 1980; extensive new and used vinyl, CDs, cassettes and video media.', '20 S Tulane St, Princeton, NJ 08542', 40.350660, -74.659040, true),
  ('Jack''s Music Shoppe', 'record_store', 'Historic music retailer dating to 1948; records and other physical formats, with in-store performances.', '30 Broad St, Red Bank, NJ 07701', 40.351067, -74.065707, true),
  ('Iris Records', 'record_store', 'Independent vinyl shop with new and used records and a broad collector-oriented selection.', '109 Brunswick St, Jersey City, NJ 07302', 40.722731, -74.051200, true),
  ('Groovy Graveyard', 'record_store', 'Independent record shop in Asbury Park''s music and arts district.', '658 Cookman Ave, Asbury Park, NJ 07712', 40.215606, -74.011948, true),
  ('Inner Groove Records', 'record_store', 'Independent used-vinyl destination with a broad back catalog.', '798 Haddon Ave, Collingswood, NJ 08108', 39.915259, -75.066699, true),
  ('The Record Collector', 'record_store', 'Established independent music shop with vinyl, CDs, memorabilia and collectibles.', '358 Farnsworth Ave, Bordentown, NJ 08505', 40.144577, -74.711074, true),
  ('Flipside Records', 'record_store', 'Used-record shop known for its crate-digging selection; featured in the 2024 documentary Flipside.', '120 Wanaque Ave, Pompton Lakes, NJ 07442', 41.005911, -74.291737, true),
  ('Revilla Grooves & Gear', 'record_store', 'Record and hi-fi shop carrying new and used LPs, 45s, 78s, box sets, CDs and audio equipment.', '126 N Main St, Milltown, NJ 08850', 40.453931, -74.441466, true),
  ('The Sharp Notes', 'record_store', 'Modern record store inside Garden State Plaza; vinyl, CDs, audio gear and in-store events.', '1 Garden State Plaza Blvd, Paramus, NJ 07652', 40.918850, -74.081413, true),
  ('Randy Now''s Man Cave', 'record_store', 'Record shop and intimate performance venue known for in-store concerts.', '119 W Ward St, Hightstown, NJ 08520', 40.267448, -74.525329, true),
  ('Boro Records', 'record_store', 'Boutique record shop with curated new and vintage vinyl, CDs and cassettes.', '59 Throckmorton St, Freehold, NJ 07728', 40.260248, -74.276958, true),
  ('14a Records', 'record_store', 'Independent shop opened in 2025; new and vintage vinyl, CDs, cassettes and collection buying.', '952 Broadway, Bayonne, NJ 07002', 40.680042, -74.104265, true),
  ('Spina Records', 'record_store', 'Independent record shop near Rutgers with a rotating selection and jazz inventory.', '118 Easton Ave, New Brunswick, NJ 08901', 40.498964, -74.452432, true),
  ('Station 1 Books & Vinyl', 'record_store', 'Record and used-book shop in a historic train-station building; also carries CDs and movies.', '1 Station Plaza, Pompton Lakes, NJ 07442', 41.006527, -74.290683, true),
  ('Lofidelic Records', 'record_store', 'Independent record shop in downtown Belmar.', '904 Main St, Belmar, NJ 07719', 40.179861, -74.025012, true),
  ('Penny Lane Records', 'record_store', 'Independent record shop with new and used physical music.', '87 Main St, Chester, NJ 07930', 40.785747, -74.695743, true),
  ('Social Club Records', 'record_store', 'Independent vinyl shop emphasizing community and discovery.', '157 Park Ave, Rutherford, NJ 07070', 40.825227, -74.109168, true),
  ('Vinyl Addiction Records', 'record_store', 'New and used records, CDs and cassettes; rock, metal and punk selections.', '7 Ridge Rd, North Arlington, NJ 07031', 40.782136, -74.138541, true),
  ('Record King', 'record_store', 'Traditional used-record shop, including LPs and 45s.', '238 Market St, Saddle Brook, NJ 07663', 40.895959, -74.089372, true),
  ('A&M Music Center', 'record_store', 'Collector-oriented shop carrying vinyl, CDs, cassettes, DVDs and music memorabilia.', '1151 Main Ave, Clifton, NJ 07011', 40.875462, -74.139986, true),
  ('Gotta Have It Vinyl', 'record_store', 'Independent vinyl shop in Lambertville''s downtown shopping district.', '12 N Main St, Lambertville, NJ 08530', 40.366551, -74.942775, true),
  ('Sky Valley Records', 'record_store', 'Independent record retailer serving the South Jersey collector community.', '618 S White Horse Pike, Somerdale, NJ 08083', 39.838632, -75.010737, true),
  ('The Vinyl Dinosaur', 'record_store', 'Physical-media shop with vinyl, CDs, cassettes, DVDs, books and audio equipment.', '655 Atlantic City Blvd, Bayville, NJ 08721', 39.899270, -74.155892, true),
  ('Tunes', 'record_store', 'South Jersey branch of the Tunes music retailer, carrying new and used records and other media.', '910 Haddonfield-Berlin Rd, Voorhees, NJ 08043', 39.847856, -74.977336, true),
  ('Mount Holly Records', 'record_store', 'Curated vinyl shop in historic downtown Mount Holly.', '68 High St, Mount Holly, NJ 08060', 39.994749, -74.788069, true),
  ('Wall to Wall Sound & Video', 'record_store', 'Independent shop with new and used vinyl across rock, punk, metal, hip-hop, jazz and soundtracks; also CDs and cassettes.', '2205 Delsea Dr, Unit B, Franklinville, NJ 08322', 39.610364, -75.074664, true),
  ('Unwind Records and Comics', 'record_store', 'Shop combining new and used vinyl with comics, manga and collectibles.', '1100 Ocean Ave N, Unit D, Asbury Park, NJ 07712', 40.221757, -73.999557, true),
  ('Severedwing', 'record_store', 'Independent physical-music retailer listed in Asbury Park record-shop directories.', '653 Cookman Ave, Asbury Park, NJ 07712', 40.215920, -74.011956, true),
  ('Music Country', 'record_store', 'Traditional independent music shop with physical-media and collector-oriented inventory.', '728 Anderson Ave, Cliffside Park, NJ 07010', 40.829435, -73.985817, true),
  ('BB''s Records', 'record_store', 'Independent record retailer appearing in North Jersey record-store directories.', '24 S Front St, Bergenfield, NJ 07621', 40.927036, -73.998947, true),
  ('Music Connection', 'record_store', 'Neighborhood music retailer with physical music inventory.', '12 Summit Ave, Elmwood Park, NJ 07407', 40.904032, -74.127109, true),
  ('EZ 2 Collect', 'record_store', 'Collectibles and music-media shop for secondhand and collectible physical media.', '133 Broadway, Elmwood Park, NJ 07407', 40.920211, -74.122425, true),
  ('Music Merchant', 'record_store', 'Independent music retailer listed in North Jersey record-store directories.', '157 Westwood Ave, Westwood, NJ 07675', 40.992139, -74.031073, true),
  ('Hidden Tracks Records', 'record_store', 'Independent record shop with a music-event component.', '520 Main St, Boonton, NJ 07005', 40.904540, -74.410029, true),
  ('Sound Effects Records', 'record_store', 'Independent record shop serving collectors in western New Jersey.', '229 Main St, Suite 6, Hackettstown, NJ 07840', 40.851877, -74.826751, true),
  ('Decades of Memories', 'record_store', 'Collectibles and vintage-media retailer appearing in regional record-shop listings.', '221 Spring St, Newton, NJ 07860', 41.056610, -74.749764, true),
  ('VinylKing Records & Collectables', 'record_store', 'Specialty vinyl and collectibles retailer.', '5 Bowling Green Pkwy, Lake Hopatcong, NJ 07849', 40.962476, -74.597495, true),
  ('The Vintage VU', 'record_store', 'Vintage-focused retail shop with records and collectibles.', '246 Water St, Unit 1B, Belvidere, NJ 07823', 40.829707, -75.078724, true),
  ('Blue Raven Records', 'record_store', 'Independent vinyl retailer in Frenchtown.', '108 Harrison St, Frenchtown, NJ 08825', 40.526771, -75.061623, true),
  ('Needle to Wax', 'record_store', 'Specialty record-shop listing in Bergen County.', '255 Herbert Ave, Closter, NJ 07624', 40.974478, -73.959823, true),
  ('The Wax Hut', 'record_store', 'Independent record shop serving the Trenton and Princeton region.', '228 Scotch Rd, Ewing Township, NJ 08628', 40.275950, -74.804124, true),
  ('21st Century Music', 'record_store', 'Collector-oriented retailer associated with classic rock, jazz, disco, soul and rare records; prior directories also show an older Paramus address.', '174 Route 17 N, Rochelle Park, NJ 07662', 40.903677, -74.071244, true),
  ('Clarizio Music Center', 'record_store', 'Independent music shop with vinyl and other physical music formats.', '2428 Bridge Ave, Suite 101, Point Pleasant, NJ 08742', 40.073273, -74.076605, true),
  ('Haddonfield Record Exchange', 'record_store', 'Record-buying, selling and trading shop with vinyl and CDs.', '415 N Haddon Ave, Haddonfield, NJ 08033', 39.903334, -75.039458, true),
  ('Record Museum', 'record_store', 'Independent physical-music retailer in South Jersey.', '110 Cushman Ave, West Berlin, NJ 08091', 39.793932, -74.918054, true),
  ('The Rock Shop', 'record_store', 'Mall-based music retailer listed in New Jersey record-store guides.', '4403 Black Horse Pike, Hamilton Mall, Mays Landing, NJ 08330', 39.453613, -74.641863, true),
  ('Yearbook Records', 'record_store', 'Independent record retailer listed in the Jersey Shore vinyl-shop network.', '629 N Main St, Lanoka Harbor, NJ 08734', 39.860938, -74.173409, true),
  ('Another Man''s Treasure', 'record_store', 'Vintage and secondhand shop with music and vinyl-related finds; not a dedicated record store.', '195 Montgomery St, Jersey City, NJ 07302', 40.717274, -74.043470, false),
  ('Soldato Books & Records', 'record_store', 'Book-and-record retailer combining literature and physical music.', '15 Sylvan St, Rutherford, NJ 07070', 40.827170, -74.103031, true),
  ('Curi-Oddities', 'record_store', 'Vintage and collectibles lead reported in record-store directories; address and operation need confirmation.', '1776 Hooper Ave, Toms River, NJ', 40.007905, -74.148748, false),
  ('Forever Vinyl', 'record_store', 'Vinyl-shop lead reported in regional directories; current storefront needs confirmation.', '1325 Englemere Blvd, Toms River, NJ', 40.008395, -74.258862, false),
  ('Mono Mono Records', 'record_store', 'Independent record-store lead from regional directories.', '13 Davenport St, Somerville, NJ', 40.570007, -74.615882, false),
  ('The Record Vault', 'record_store', 'Record-store lead from regional directories.', '81 Route 31, Pennington, NJ', 40.345633, -74.795489, false),
  ('SOMA Sounds', 'record_store', 'Record-store lead from regional directories.', '411 Ridgewood Rd, Maplewood, NJ', 40.742172, -74.273422, false),
  ('BackSpin Records', 'record_store', 'Record-store lead from regional directories.', '725 Lincoln Blvd, Middlesex, NJ', 40.573524, -74.492057, false),
  ('Creepella''s Posh Pit / Dizzy Edge Records', 'record_store', 'Combined vintage and record-store lead from regional directories.', '243 High St, Burlington, NJ', 40.079754, -74.858864, false),
  ('Panoply Books', 'record_store', 'Bookshop lead with possible physical-music overlap; not confirmed as a dedicated record store.', '46 N Union St, Lambertville, NJ', 40.367431, -74.945272, false),
  ('Keyport Music Center', 'record_store', 'Music retailer lead from regional directories.', '3 W Front St, Keyport, NJ', 40.437666, -74.202300, false),
  ('The Metal Music Stop', 'record_store', 'Specialty music retailer lead from regional directories.', '35 W Front St, Keyport, NJ', 40.437453, -74.203445, false),
  ('The Place for Vintage Music and Antiques', 'record_store', 'Vintage music and antiques lead from regional directories.', '1 E Front St, Keyport, NJ', 40.437804, -74.201937, false),
  ('The Statuary', 'listening_bar', 'Intimate jazz listening room with close-up performances, emerging artists and multidisciplinary arts.', '53 Congress St, Jersey City, NJ 07307', 40.749287, -74.042350, true),
  ('Sweet Vinyl Cafe', 'listening_bar', 'Vinyl café combining new and used records, coffee, sweets, books, music publications and local artist programming.', '23 Diamond Spring Rd, Denville, NJ 07834', 40.893165, -74.478116, true),
  ('BRVSH CUL7UR3', 'listening_bar', 'Jazz café and lounge combining live performances, cocktails, dining and cultural programming.', '482 Cedar Ln, Teaneck, NJ 07666', 40.889261, -74.022995, true),
  ('Shanghai Jazz', 'listening_bar', 'Established jazz restaurant pairing live jazz with Asian-inspired cuisine and cocktails.', '24 Main St, Madison, NJ 07940', 40.759672, -74.416122, true),
  ('Moore''s Lounge', 'listening_bar', 'Historic neighborhood jazz lounge known for intimate jam sessions and community performances.', '189 Monticello Ave, Jersey City, NJ 07304', 40.721192, -74.070490, true),
  ('Candlelight Lounge / Escape Lounge', 'listening_bar', 'Jazz and blues performance venue; current programming has been advertised under Candle Light Events at Escape Lounge.', '24 Passaic St, Trenton, NJ 08618', 40.223479, -74.769817, true),
  ('Factory Records – The Lounge', 'listening_bar', 'Lounge associated with a record store; hosts listening parties, concerts and music-community gatherings.', '158 W Clinton St, Dover, NJ 07801', 40.890521, -74.564779, true),
  ('Revilla Grooves & Gear – Performance Lounge', 'listening_bar', 'In-store performance lounge within a record and hi-fi retailer.', '126 N Main St, Milltown, NJ 08850', 40.453931, -74.441466, true),
  ('Pet Shop', 'listening_bar', 'Rock-and-roll bar with live music, DJs, vinyl showcases, jazz sessions and a basement cocktail lounge.', '193 Newark Ave, Jersey City, NJ 07302', 40.721204, -74.045990, true),
  ('The Brightside Tavern', 'listening_bar', 'Neighborhood tavern with live entertainment and recurring jazz programming.', '141 Bright St, Jersey City, NJ 07302', 40.718069, -74.051487, true),
  ('Thumbody', 'listening_bar', 'Coffee shop and record store with specialty coffee, pastries, publications and vinyl.', '80 E Route 4, Paramus, NJ 07652', 40.917884, -74.064573, true),
  ('Clement''s Place', 'listening_bar', 'Jazz-club lead in Newark''s jazz network; current walk-in operation and event calendar need reconfirmation.', '15 Washington St, Newark, NJ 07102', 40.744343, -74.171097, false),
  ('Medley''s Bayou', 'listening_bar', 'Louisiana-inspired restaurant and live-music destination appearing in jazz-venue listings.', '980 Teaneck Rd, Teaneck, NJ 07666', 40.888608, -74.005232, true),
  ('Debonair Music Hall', 'listening_bar', 'Live-performance venue presenting concerts and music programming; more concert room than listening lounge.', '1409 Queen Anne Rd, Teaneck, NJ 07666', 40.901663, -74.004701, true),
  ('The Lizzie Rose Music Room', 'listening_bar', 'Intimate performance space with a listening-room sensibility.', '217 E Main St, Tuckerton, NJ 08087', 39.604314, -74.336252, true),
  ('The Vogel', 'listening_bar', 'Live-music venue within the Count Basie Center complex, presenting contemporary artists and varied genres.', '99 Monmouth St, Red Bank, NJ 07701', 40.348895, -74.070198, true),
  ('Birch Hoboken', 'dancing_bar', 'Multi-level nightclub with weekend DJs, sound and lighting, VIP areas and house, hip-hop, R&B, throwbacks and pop.', '92 River St, Hoboken, NJ 07030', 40.736833, -74.029126, true),
  ('Six26', 'dancing_bar', 'LGBTQ+ cocktail lounge and rooftop venue with DJ-driven dancing, themed events and drag programming.', '128 Christopher Columbus Dr, Jersey City, NJ 07302', 40.720119, -74.044267, true),
  ('Porta', 'dancing_bar', 'Restaurant, rooftop and late-night destination hosting DJ events and weekend dance parties.', '135 Newark Ave, Jersey City, NJ 07302', 40.720071, -74.043768, true),
  ('Under The Boot', 'dancing_bar', 'Speakeasy-style cocktail lounge with late-night DJ programming and an intimate party atmosphere.', '116 Newark Ave, Jersey City, NJ 07302', 40.720042, -74.042644, true),
  ('BarCode Entertainment Complex', 'dancing_bar', 'Large nightlife complex with DJs, dancing, live events, drinks and food.', '429 N Broad St, Elizabeth, NJ 07208', 40.672097, -74.213660, true),
  ('Asbury Lanes', 'dancing_bar', 'Historic bowling alley, concert venue and nightlife destination; alternative, indie and rock programming, with some dance-oriented events.', '209 4th Ave, Asbury Park, NJ 07712', 40.223208, -74.001940, true),
  ('Fat Taco', 'dancing_bar', 'Mexican restaurant and nightlife destination with weekend DJ parties and brunch events.', '32 Hudson Pl, Hoboken, NJ 07030', 40.736063, -74.029274, true),
  ('Wild Moose Saloon', 'dancing_bar', 'Country-themed bar with country DJs and dancing.', '105 Hudson St, Hoboken, NJ 07030', 40.736660, -74.029132, true)
) as v(title, type, description, address, latitude, longitude, active)
where not exists (
  select 1 from public.discover_posts p
   where lower(p.title) = lower(v.title)
     and p.type = v.type
     and lower(p.address) = lower(v.address)
);

commit;
