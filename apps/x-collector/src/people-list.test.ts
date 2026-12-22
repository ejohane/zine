import { describe, expect, it } from 'vitest';
import { fetchZinePeople, planListSync } from './people-list';

describe('Zine people X List', () => {
  it('reads the people followed in Zine, dropping anything that is not an X handle', async () => {
    const asked: string[] = [];
    const people = await fetchZinePeople(
      { apiUrl: 'https://api.example', token: 'zine2_test' },
      (async (input: URL, init: RequestInit) => {
        asked.push(`${String(input)} ${new Headers(init.headers).get('authorization')}`);
        return new Response(
          JSON.stringify({
            people: [
              { personId: 'per_a', name: 'David Senra', handle: 'DavidSenra' },
              { personId: 'per_b', name: 'Broken', handle: 'not a handle!' },
            ],
          })
        );
      }) as unknown as typeof fetch
    );
    expect(asked).toEqual(['https://api.example/v1/people/x-list Bearer zine2_test']);
    expect(people).toEqual([{ personId: 'per_a', name: 'David Senra', handle: 'davidsenra' }]);
  });

  it('plans adds and removals against the current members', () => {
    const plan = planListSync(
      [
        { personId: 'a', name: 'A', handle: 'alpha' },
        { personId: 'b', name: 'B', handle: 'beta' },
      ],
      ['@Alpha', 'gamma']
    );
    expect(plan.add.map((person) => person.handle)).toEqual(['beta']);
    expect(plan.remove).toEqual(['gamma']);
    expect(plan.keep).toEqual(['alpha']);
  });
});
