import { BookOpen, FileText, Headphones, LayoutGrid, MessageSquare, Play } from 'lucide-react';
import type { LucideIcon } from 'lucide-react';
import type { ReactNode } from 'react';
import { sections } from './model';
import type { Section } from './model';

const tabs: Record<Section, [string, LucideIcon]> = {
  Home: ['All', LayoutGrid],
  Podcasts: ['Podcasts', Headphones],
  Articles: ['Articles', FileText],
  Videos: ['Videos', Play],
  Posts: ['Posts', MessageSquare],
  Books: ['Books', BookOpen],
};
/** The iPhone's order. */
const order: Section[] = ['Home', 'Videos', 'Podcasts', 'Articles', 'Posts', 'Books'];

/**
 * The format filters as pills, names only (Erik asked for no counts). Anything in `end` (the
 * round Save and Settings buttons on Home) sits at the far right of the row.
 */
export function LibraryTabs({
  section,
  choose,
  end,
}: {
  section: Section;
  choose: (next: Section) => void;
  end?: ReactNode;
}) {
  return (
    <nav className="sp-tabs" aria-label="Content filters">
      {order
        // Books is chosen in the Library; here it shows only while it is still chosen.
        .filter((id) => id === section || (sections as readonly Section[]).includes(id))
        .map((id) => {
          const [label, Icon] = tabs[id];
          return (
            <button key={id} type="button" aria-pressed={section === id} onClick={() => choose(id)}>
              <Icon aria-hidden="true" />
              <span>
                <small>{label}</small>
              </span>
            </button>
          );
        })}
      {end && <div className="sp-tabs__end">{end}</div>}
    </nav>
  );
}
