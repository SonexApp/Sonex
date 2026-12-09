-- SCH-06 / D-27: users.address held free text (potentially a street address)
-- that every signed-in user could read. Replace it with an optional, short
-- neighborhood ("Bushwick", "Jersey City Heights"). The column privilege from
-- BUG-03 (clients may update address) follows the renamed column.
alter table public.users rename column address to neighborhood;
update public.users set neighborhood = left(trim(neighborhood), 60) where neighborhood is not null;
update public.users set neighborhood = null where neighborhood = '';
alter table public.users
  add constraint users_neighborhood_length check (neighborhood is null or char_length(neighborhood) <= 60);
