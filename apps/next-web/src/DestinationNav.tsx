import { House, Inbox, LibraryBig, Search, Users } from 'lucide-react';
import type { LucideIcon } from 'lucide-react';

/** The app's places, in the iPhone tab bar's order. Search sits apart, in its own circle. */
const destinations = {
  Home: House,
  Library: LibraryBig,
  People: Users,
  Inbox,
  Search,
} satisfies Record<string, LucideIcon>;
export type Destination = keyof typeof destinations;
const inCapsule: Destination[] = ['Home', 'Library', 'People', 'Inbox'];

export function readDestination(): Destination {
  const value = new URLSearchParams(location.search).get('view');
  return (
    (Object.keys(destinations).find((name) => name.toLowerCase() === value) as
      | Destination
      | undefined) ?? 'Home'
  );
}

/**
 * The tab bar, as on the iPhone (Dec 2026): a floating frosted capsule at the bottom of the
 * screen with Home, Library, People and Inbox, the current one on a raised pill in orange, and
 * Search in its own circle beside it. On a desktop-sized screen (Erik, 20 Dec 2026: the web
 * should push past the phone layout) the same bar is a slim header across the top instead, with
 * the name, the tabs and a search field, so nothing floats over the page (`desk-home.css`).
 */
export function DestinationNav({
  current,
  choose,
}: {
  current: Destination;
  choose: (next: Destination) => void;
}) {
  const tab = (name: Destination, className: string) => {
    const Icon = destinations[name];
    return (
      <button
        key={name}
        type="button"
        className={className}
        aria-label={name}
        aria-current={current === name ? 'page' : undefined}
        onClick={() => choose(name)}
      >
        <Icon aria-hidden="true" />
        {name !== 'Search' ? (
          <span aria-hidden="true">{name}</span>
        ) : (
          <span className="tab-bar__search-label" aria-hidden="true">
            Search your library
          </span>
        )}
      </button>
    );
  };
  return (
    <nav className="tab-bar" aria-label="Destinations">
      <span className="tab-bar__brand" aria-hidden="true">
        Zine
      </span>
      <div className="tab-bar__capsule">{inCapsule.map((name) => tab(name, 'tab-bar__tab'))}</div>
      {tab('Search', 'tab-bar__search')}
    </nav>
  );
}
