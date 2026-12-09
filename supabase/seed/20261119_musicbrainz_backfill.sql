-- SNX-20 / D-27: backfill vinyl_entries.musicbrainz_release_id (Nov 19, 2026).
-- Matched against MusicBrainz by barcode, then catalog number + artist, then
-- title + artist (score >= 90, nearest year). 35 / 35 records matched.
update public.vinyl_entries v set musicbrainz_release_id = m.mbid
  from (values
    ('12fcf70f-4994-4d10-b70d-b7a6fc0f2375'::uuid, '4881f73f-11d2-44c1-bb8e-b6319f9965de'),  -- catno: Lonely Dancer
    ('2a8f0583-6677-4c7b-82af-e6fe7ebc4200'::uuid, 'a18e47bc-c6fb-4f73-bb92-24a2bf8e4057'),  -- barcode: Barbra Streisand’s Greatest Hits
    ('8018a90b-8bf9-419a-92ff-cf67c698446b'::uuid, '2c244bca-f6b0-408c-aa9c-0e3a693d8f5e'),  -- barcode: Appetite for Destruction
    ('1d95849a-6cfe-4fab-8218-17ad12098dc7'::uuid, '025a2f4b-8ab9-3e38-8969-79e5ca717d98'),  -- barcode: Rock and Roll Music
    ('18219183-3768-420f-ad82-bbae25472f65'::uuid, '4881f73f-11d2-44c1-bb8e-b6319f9965de'),  -- catno: Lonely Dancer
    ('a12b21a0-67be-4a90-ad41-04c6b011844e'::uuid, '4f3a0a39-88b0-485f-86ef-00639c8f0550'),  -- barcode: When I Get Home
    ('0094a668-93ae-4d6a-b65f-4f4d9d32767b'::uuid, '646a6b74-4bb5-4b12-9cf3-060caccc3879'),  -- catno: Sticky Fingers
    ('030c3f7b-b81c-430a-9c9f-018e18f1bd9e'::uuid, 'a153553b-5b7f-4630-b322-6aca4ce4fffd'),  -- title: People Like Us
    ('10894e3b-0a3c-4e42-8acf-a62f5fc22c2b'::uuid, 'a18e47bc-c6fb-4f73-bb92-24a2bf8e4057'),  -- barcode: Barbra Streisand’s Greatest Hits
    ('ce0249e6-d97e-45d0-95a1-5d8eb07fd93e'::uuid, 'c45e0e0e-48c9-4441-aac3-2f2b34202d3c'),  -- barcode: 21
    ('1f1fe8e8-a55b-4750-a350-6add9eb00ec0'::uuid, 'c45e0e0e-48c9-4441-aac3-2f2b34202d3c'),  -- barcode: 21
    ('75f97ab8-a3a5-4d76-9e2d-6883e8a8c936'::uuid, '6d541211-c604-4344-a799-11adfea40c9d'),  -- barcode: 30
    ('4aad6a59-9d17-4a72-931d-aac63d21bc12'::uuid, 'cd0e5972-4e9f-44a8-aea2-5466f5eed457'),  -- barcode: Golden Hour
    ('813e2dca-c6fa-40d0-b26a-4708f39870ef'::uuid, '2de6d2c1-349b-4f89-9b84-9653624293a4'),  -- barcode: good kid, m.A.A.d city
    ('b7866e38-13f5-4297-bae8-59436ee2bd56'::uuid, 'd962df8e-09d0-41d6-945f-f95b648cf844'),  -- barcode: Monica
    ('84ff52bd-52c7-4348-8464-ee25cf802b96'::uuid, '9a4df5ff-faa2-4e62-8542-dc7684e62bf2'),  -- barcode: The Dark Side of the Moon
    ('fba847c0-6e61-413f-8385-bb06d1307424'::uuid, '6d034ec4-ae79-408f-9d66-e4fdb20f6e84'),  -- barcode: NEVER ENOUGH
    ('c16b6a5b-230c-417d-86aa-b3486618069b'::uuid, 'c54636fc-0fc7-456a-b883-aeb7f06e77c0'),  -- barcode: Toys in the Attic
    ('23b2340b-cda0-4c46-acaf-6d3cedc72082'::uuid, 'a8a67012-0aa4-4a41-a9d7-f1c4f32414c3'),  -- barcode: IGOR
    ('dd9fb7fa-38ce-4766-aba4-4024f42d1a9f'::uuid, 'e2451d9f-844a-449b-b552-7b94380cbcf8'),  -- barcode: The Queen Is Dead
    ('f2390758-2611-4bc7-a806-3a767aac2961'::uuid, '439e06b8-ceb3-4e7f-aab1-ddf9c0c52a4b'),  -- barcode: Jesus Christ Superstar
    ('2b6af433-6bd3-4f04-9458-3181a9696746'::uuid, '9fe7c486-57ea-450c-839a-c3a04d4d266b'),  -- barcode: The Album
    ('501f3cb5-12c5-4bbd-8cf9-fc92ae5bdcd1'::uuid, 'd2191a06-fa49-45d1-9265-b92da85cd6dd'),  -- barcode: A Star Is Born Soundtrack
    ('ba81155b-47b4-4bfc-afaf-7d8c67b19b58'::uuid, 'cd0e5972-4e9f-44a8-aea2-5466f5eed457'),  -- barcode: Golden Hour
    ('da7aea8e-3e75-4e2d-8cbf-78183c1fb65b'::uuid, '8843f816-0599-40fc-be20-f2caf3dae5eb'),  -- barcode: Album 1700
    ('6b9ea10e-9760-432d-ac14-73f5a1814648'::uuid, 'd962df8e-09d0-41d6-945f-f95b648cf844'),  -- barcode: Monica
    ('2ae5f287-9dad-40b0-b6ba-1f059583db4e'::uuid, 'efd76a1d-551d-4cc5-a0ae-dc8e0dbd643b'),  -- barcode: COWBOY CARTER
    ('0f5e026c-82ac-4630-99ac-85c86a121dcb'::uuid, '6f8ffe73-5b01-4f80-b15a-bd7cfb875fcc'),  -- barcode: BEYONCÉ (platinum edition)
    ('2c089109-d390-43f6-9a92-aae457bf392b'::uuid, 'a2b4269a-ba03-412c-a2e1-5f2a565d10c1'),  -- barcode: you seem pretty sad for a girl so in love
    ('6ef1a37a-67b2-45e9-bfca-fe4f2e16b87c'::uuid, '8d12edfe-9f37-4b92-bbbb-da9f79a432ef'),  -- barcode: Midnights
    ('3da88ee9-f4ba-47d5-99d8-527da78ea67b'::uuid, '56764c4c-1f81-4859-a981-9f0dd6ec9058'),  -- barcode: BLACKOUT
    ('dc7c9fc5-9a26-49dd-9be4-54fd666fcf97'::uuid, '307fb6dd-fb8e-4546-a900-0a6568a288aa'),  -- barcode: Something to Give Each Other
    ('9d36d7e2-a3ce-494a-89a3-677632a7a400'::uuid, '45d179c6-e69a-475e-a0f1-d356388c980d'),  -- barcode: GUTS (spilled)
    ('eedc2cf4-31ff-459b-9947-123de347e596'::uuid, 'dc37f97c-3d03-4b5f-b722-33d6a552b13a'),  -- barcode: you seem pretty sad for a girl so in love
    ('9990d113-9c47-4998-b516-62f6de019aab'::uuid, '9a4df5ff-faa2-4e62-8542-dc7684e62bf2')  -- barcode: The Dark Side of the Moon
  ) as m(id, mbid)
 where v.id = m.id and v.musicbrainz_release_id is null;
