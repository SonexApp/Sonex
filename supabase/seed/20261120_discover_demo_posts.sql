-- Demo Discover posts from existing users around Jersey City (owner request,
-- Nov 20). Times are relative to the current hour, so re-running refreshes them: the
-- previous seed rows (metadata.source = 'seed-nov20') are removed first.
-- The location trigger keeps exact addresses of crate drops / scouting /
-- collection sales private (SNX-27) exactly as for app-created posts.

delete from public.discover_posts where metadata->>'source' = 'seed-nov20';

insert into public.discover_posts
  (author_id, type, title, description, address, latitude, longitude,
   metadata, active, starts_at, expires_at, crate_id, record_id)
values
  -- DJ sets
  ('2d9fc843-2397-45b5-81a4-3071e1883c51', 'dj_set', 'Calvin Live: Soul & Funk Night',
   'All-vinyl soul and funk set. Bring a crate, request a track.',
   'Grove St PATH Plaza, Jersey City, NJ', 40.7196, -74.0431,
   '{"source":"seed-nov20"}', true, date_trunc('hour', now()) + interval '3 hours', date_trunc('hour', now()) + interval '6 hours', null, null),
  ('7d177445-7a30-43a0-a659-59532b976082', 'dj_set', 'Jasmine''s Sunday Jams',
   'Chill afternoon set in the park. Funky Tunes crate on the decks.',
   'Hamilton Park, Jersey City, NJ', 40.7276, -74.0449,
   '{"source":"seed-nov20","crate_id":"024585f2-f1df-45fe-a22a-c701ee238fd4"}', true, date_trunc('hour', now()) + interval '2 days', date_trunc('hour', now()) + interval '2 days 4 hours',
   '024585f2-f1df-45fe-a22a-c701ee238fd4', null),
  ('788f0cee-f4cc-4c61-8d59-aa4ce79675fb', 'dj_set', 'ricky.spinss: Jazz Hour',
   'Spinning the Jazz crate front to back. Come through!',
   'Van Vorst Park, Jersey City, NJ', 40.7177, -74.0479,
   '{"source":"seed-nov20","crate_id":"66983c60-5c7b-4a0d-ad8a-c33be11f30c5"}', true, date_trunc('hour', now()) - interval '30 minutes', date_trunc('hour', now()) + interval '90 minutes',
   '66983c60-5c7b-4a0d-ad8a-c33be11f30c5', null),

  -- Record swaps
  ('2d9fc843-2397-45b5-81a4-3071e1883c51', 'record_swap', 'Journal Square Swap Meet',
   'Bring some, swap some. All genres welcome.',
   'Journal Square Plaza, Jersey City, NJ', 40.7330, -74.0625,
   '{"source":"seed-nov20"}', true, date_trunc('hour', now()) + interval '1 day', date_trunc('hour', now()) + interval '1 day 3 hours', null, null),
  ('b1a9f973-b2b0-457f-84e7-e182cf9f4fa7', 'record_swap', 'Lil rick''s Record Swap',
   'Trading pop and indie. I''ll bring two crates.',
   'Newport Centre, Jersey City, NJ', 40.7270, -74.0377,
   '{"source":"seed-nov20"}', true, date_trunc('hour', now()) + interval '4 days', date_trunc('hour', now()) + interval '4 days 2 hours', null, null),

  -- Collection sale (address revealed when it starts)
  ('484ef607-271b-4677-984d-dfb6e1156209', 'collection_sale', 'Admin''s Collection Sale',
   'Downsizing my collection. Everything''s tagged and priced.',
   '150 Bay St, Jersey City, NJ', 40.7210, -74.0400,
   '{"source":"seed-nov20"}', true, date_trunc('hour', now()) + interval '5 hours', date_trunc('hour', now()) + interval '8 hours', null, null),

  -- General event
  ('7d177445-7a30-43a0-a659-59532b976082', 'event', 'Vinyl Listening Picnic',
   'Bring a portable player and a favorite record.',
   'Liberty State Park, Jersey City, NJ', 40.7044, -74.0550,
   '{"source":"seed-nov20"}', true, date_trunc('hour', now()) + interval '3 days', date_trunc('hour', now()) + interval '3 days 3 hours', null, null),

  -- Crate drops (limited lifetime from now)
  ('2d9fc843-2397-45b5-81a4-3071e1883c51', 'crate_drop', 'Calvin''s Crate Drop',
   'Fresh crate of records up for grabs nearby. Come dig through what I''m selling!',
   '30 Montgomery St, Jersey City, NJ', 40.7160, -74.0360,
   '{"source":"seed-nov20","crate_id":"f997ed13-3fc1-42f6-b004-6fac7a9921d1"}', true,
   null, date_trunc('hour', now()) + interval '5 hours', 'f997ed13-3fc1-42f6-b004-6fac7a9921d1', null),
  ('7d177445-7a30-43a0-a659-59532b976082', 'crate_drop', 'Jasmine''s Crate Drop',
   'Clearing out duplicates. First come, first served.',
   '230 Newark Ave, Jersey City, NJ', 40.7234, -74.0480,
   '{"source":"seed-nov20","crate_id":"d609275a-cde0-4a3b-8ca1-4bdb8f55dff4"}', true,
   null, date_trunc('hour', now()) + interval '2 hours', 'd609275a-cde0-4a3b-8ca1-4bdb8f55dff4', null),

  -- Scouting (looking for a wishlist record)
  ('788f0cee-f4cc-4c61-8d59-aa4ce79675fb', 'scouting', 'Looking for COWBOY CARTER',
   'Got a copy? Send me an offer. I can trade from my For Sale crate.',
   '75 Montgomery St, Jersey City, NJ', 40.7155, -74.0420,
   '{"source":"seed-nov20","crate_id":"38d01a08-ca36-41ee-ab5d-14242c7e5de9"}', true, null, date_trunc('hour', now()) + interval '3 days',
   '38d01a08-ca36-41ee-ab5d-14242c7e5de9', '2ae5f287-9dad-40b0-b6ba-1f059583db4e'),
  ('b1a9f973-b2b0-457f-84e7-e182cf9f4fa7', 'scouting', 'Looking for The Dark Side of the Moon',
   'Original pressing preferred, but open to reissues.',
   '1 Exchange Pl, Jersey City, NJ', 40.7163, -74.0330,
   '{"source":"seed-nov20","crate_id":"6f26bceb-b7ad-44a1-bba2-9c5a77cf3701"}', true, null, date_trunc('hour', now()) + interval '1 day',
   '6f26bceb-b7ad-44a1-bba2-9c5a77cf3701', '9990d113-9c47-4998-b516-62f6de019aab');
