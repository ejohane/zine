/**
 * The "Zine people" X List: the X accounts of the people Erik follows in Zine
 * (`GET /v1/people/x-list` on the Zine API), compared with the List's current members so the
 * collector knows whom to add and remove before it captures the List (docs/x-timeline-archive.md,
 * "Zine people").
 */

export interface ZinePerson {
  personId: string;
  name: string;
  handle: string;
}

export const handleOf = (value: string) => value.trim().replace(/^@/, '').toLowerCase();

export async function fetchZinePeople(
  options: { apiUrl: string; token: string },
  fetcher: typeof fetch = fetch
): Promise<ZinePerson[]> {
  const response = await fetcher(new URL('/v1/people/x-list', options.apiUrl), {
    headers: { authorization: `Bearer ${options.token}`, accept: 'application/json' },
  });
  if (!response.ok) throw new Error(`Zine API answered ${response.status} for /v1/people/x-list`);
  const body = (await response.json()) as { people?: unknown };
  if (!Array.isArray(body.people)) throw new Error('Unexpected /v1/people/x-list answer');
  return body.people.flatMap((value) => {
    const person = value as Partial<ZinePerson>;
    return typeof person.handle === 'string' && /^@?[A-Za-z0-9_]{1,15}$/.test(person.handle)
      ? [
          {
            personId: String(person.personId ?? ''),
            name: String(person.name ?? person.handle),
            handle: handleOf(person.handle),
          },
        ]
      : [];
  });
}

/** Whom to add to and remove from the List so it matches the people followed in Zine. */
export function planListSync(people: ZinePerson[], members: string[]) {
  const want = new Map(people.map((person) => [person.handle, person]));
  const have = new Set(members.map(handleOf).filter(Boolean));
  return {
    add: [...want.values()].filter((person) => !have.has(person.handle)),
    remove: [...have].filter((handle) => !want.has(handle)).sort(),
    keep: [...have].filter((handle) => want.has(handle)).sort(),
  };
}
