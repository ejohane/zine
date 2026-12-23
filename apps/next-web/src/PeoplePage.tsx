import { useEffect, useState } from 'react';
import { BookOpen, ChevronLeft, ChevronRight } from 'lucide-react';
import { Avatar, ShelfView } from './LibraryPage';
import type { Shelf } from './LibraryPage';
import { message } from './live-api';
import type { API } from './live-api';

type Make = { creator: string; role: string; platform?: string | null; following: boolean };
type Person = {
  id: string;
  name: string;
  imageUrl?: string | null;
  makes: Make[];
  following: boolean;
  total: number;
  newCount: number;
};
type Member = { memberId: string; name?: string | null; received: number; opened: number };
type Activity = {
  kind: string;
  memberId: string;
  name?: string | null;
  zineTitle: string;
  at: string;
};
export type PeopleOverview = {
  circle: { members: Member[]; activity: Activity[] };
  following: { total: number; people: Person[] };
  network: { total: number; people: Person[] };
};

/** "The Long Field · Imani Hart": the shows and channels a person makes, without repeats. */
function makesLine(person: Person) {
  return [...new Set(person.makes.map((make) => make.creator))].join(' · ');
}
const plural = (value: number, one: string) => `${value} ${one}${value === 1 ? '' : 's'}`;

/** "Priya sent you Weekend listening" / "Sam opened Things worth your evening". */
function activityLine(activity: Activity) {
  const who = activity.name || 'A friend';
  return activity.kind === 'received'
    ? `${who} sent you ${activity.zineTitle}`
    : `${who} opened ${activity.zineTitle}`;
}

/**
 * The People tab, as on the iPhone (Erik, 10 Dec 2026, from `people-mockups`): three sections,
 * people only. Inner circle is who you swapped zines with; Following is the people behind your
 * subscriptions; Network is everyone else behind your saves. A person opens what they made.
 */
export function PeoplePage({
  api,
  open,
  hrefFor,
  offline,
}: {
  api: API;
  open: (id: string) => void;
  hrefFor: (id: string) => string;
  offline: boolean;
}) {
  const [overview, setOverview] = useState<PeopleOverview>();
  const [error, setError] = useState('');
  // A person tapped on a bookmark page arrives as `?creator=`, opening what they make.
  const fromLink = (): Shelf | null => {
    const creator = new URLSearchParams(location.search).get('creator');
    return creator ? { kind: 'creator', name: creator } : null;
  };
  const [shelf, setShelf] = useState<Shelf | null>(fromLink);
  useEffect(() => {
    // Only a link opens a shelf here; going back to a bookmark keeps the shelf it came from.
    const pop = () => {
      const next = fromLink();
      if (next) setShelf(next);
    };
    window.addEventListener('popstate', pop);
    return () => window.removeEventListener('popstate', pop);
  }, []);
  const [all, setAll] = useState<'following' | 'network' | null>(null);
  useEffect(() => {
    if (offline) {
      setError('Connect to see the people in your library.');
      return;
    }
    let stopped = false;
    api
      .request<PeopleOverview>('GET', '/v1/people')
      .then((value) => !stopped && setOverview(value))
      .catch((reason) => !stopped && setError(message(reason)));
    return () => {
      stopped = true;
    };
  }, [api, offline]);
  useEffect(() => {
    window.scrollTo(0, 0);
  }, [shelf, all]);
  const openPerson = (person: Person) =>
    setShelf({ kind: 'creator', name: person.makes[0]?.creator ?? person.name });
  if (shelf)
    return (
      <ShelfView
        api={api}
        shelf={shelf}
        section="Home"
        open={open}
        hrefFor={hrefFor}
        back={() => {
          const url = new URL(location.href);
          if (url.searchParams.has('creator')) {
            url.searchParams.delete('creator');
            history.replaceState(null, '', url.pathname + url.search);
          }
          setShelf(null);
        }}
        openShelf={setShelf}
      />
    );
  const followingRows = (people: Person[]) => (
    <div className="ppl-rows">
      {people.map((person) => (
        <button key={person.id} type="button" onClick={() => openPerson(person)}>
          <Avatar name={person.name} image={person.imageUrl} />
          <span className="ppl-rows__text">
            <span className="ppl-rows__name">{person.name}</span>
            <span className="ppl-rows__makes">{makesLine(person)}</span>
          </span>
          {person.newCount > 0 && <span className="ppl-rows__new">{person.newCount} new</span>}
          <ChevronRight aria-hidden="true" className="ppl-rows__chevron" />
        </button>
      ))}
    </div>
  );
  const networkGrid = (people: Person[]) => (
    <div className="lib-people">
      {people.map((person) => (
        <button key={person.id} type="button" onClick={() => openPerson(person)}>
          <Avatar name={person.name} image={person.imageUrl} />
          <span className="lib-people__name">{person.name}</span>
          <span className="lib-people__meta">In {plural(person.total, 'save')}</span>
        </button>
      ))}
    </div>
  );
  if (all && overview)
    return (
      <div className="lib ppl">
        <header className="lib-title lib-title--shelf">
          <button
            type="button"
            className="round-button"
            aria-label="Back"
            onClick={() => setAll(null)}
          >
            <ChevronLeft aria-hidden="true" />
          </button>
          <h1>{all === 'following' ? 'Following' : 'Network'}</h1>
        </header>
        {all === 'following'
          ? followingRows(overview.following.people)
          : networkGrid(overview.network.people)}
      </div>
    );
  const circle = overview?.circle;
  return (
    <div className="lib ppl">
      <header className="lib-title">
        <h1>People</h1>
      </header>
      {error && (
        <p className="inline-error" role="alert">
          {error}
        </p>
      )}
      {!overview && !error && <p role="status">Finding your people…</p>}
      {overview && (
        <div className="ppl-columns">
          <section aria-labelledby="ppl-circle" className="ppl-circle">
            <div className="lib-heading">
              <h2 id="ppl-circle">Inner circle</h2>
              {circle!.members.length > 0 && (
                <span className="ppl-count">{circle!.members.length}</span>
              )}
            </div>
            {circle!.members.length ? (
              <>
                <div className="lib-people lib-people--circle">
                  {circle!.members.map((member) => (
                    <span key={member.memberId} className="lib-people__person">
                      <Avatar name={member.name || 'A friend'} />
                      <span className="lib-people__name">{member.name || 'A friend'}</span>
                      <span className="lib-people__meta">
                        {member.received
                          ? plural(member.received, 'zine')
                          : member.opened
                            ? 'Opened yours'
                            : 'In your circle'}
                      </span>
                    </span>
                  ))}
                </div>
                {circle!.activity.length > 0 && (
                  <ul className="ppl-activity">
                    {circle!.activity.slice(0, 4).map((activity) => (
                      <li key={activity.kind + activity.memberId + activity.at}>
                        <Avatar name={activity.name || 'A friend'} />
                        <span>{activityLine(activity)}</span>
                      </li>
                    ))}
                  </ul>
                )}
              </>
            ) : (
              <div className="ppl-empty">
                <BookOpen aria-hidden="true" />
                <h3>Your circle starts with a zine</h3>
                <p>
                  Send someone a zine link from the Zine app. When they open it, you’re in each
                  other’s circle, and what you share goes both ways.
                </p>
              </div>
            )}
          </section>
          <div className="ppl-rest">
            <section aria-labelledby="ppl-following">
              <div className="lib-heading lib-heading--stacked">
                <h2 id="ppl-following">Following</h2>
                {overview.following.total > overview.following.people.length && (
                  <button type="button" className="lib-see-all" onClick={() => setAll('following')}>
                    See all {overview.following.total}
                    <ChevronRight aria-hidden="true" />
                  </button>
                )}
                <p>The people behind your subscriptions</p>
              </div>
              {overview.following.people.length ? (
                followingRows(overview.following.people.slice(0, 6))
              ) : (
                <p className="lib-empty">Follow a show or a channel and its people appear here.</p>
              )}
            </section>
            <section aria-labelledby="ppl-network">
              <div className="lib-heading lib-heading--stacked">
                <h2 id="ppl-network">Network</h2>
                {overview.network.total > 8 && (
                  <button type="button" className="lib-see-all" onClick={() => setAll('network')}>
                    See all {new Intl.NumberFormat('en').format(overview.network.total)}
                    <ChevronRight aria-hidden="true" />
                  </button>
                )}
                <p>People in your saves you don’t follow</p>
              </div>
              {networkGrid(overview.network.people.slice(0, 8))}
            </section>
          </div>
        </div>
      )}
    </div>
  );
}
