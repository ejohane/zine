-- unavatar.io answers {status, data:{url}}, which the first X-picture release read as "no avatar"
-- (docs/people.md, "Pictures"). Every handle checked so far without a picture is checked again.
UPDATE people_x_avatars SET checked_at=NULL, attempts=0, error=NULL WHERE url IS NULL;
