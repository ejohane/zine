import { useEffect, useLayoutEffect, useMemo, useRef, useState } from 'react';
import type { FormEvent, MouseEvent, ReactNode } from 'react';
import {
  AudioWaveform,
  Bookmark,
  Check,
  Cloud,
  Compass,
  Ellipsis,
  Plus,
  Radio,
} from 'lucide-react';
import type { API, RemoteItem } from './live-api';
import {
  NEUTRAL_TINT,
  OPEN_TITLE,
  aboutText,
  actionLabel,
  chapterStamp,
  chapterUrl,
  dayLabel,
  episodeLinks,
  heroDescription,
  isBookmarked,
  hostOf,
  kindOf,
  lengthLabel,
  linkParts,
  mentions,
  mentionsHeading,
  shownByline,
  orderSiblings,
  pageSections,
  sourceMark,
  storedPost,
  threadPosts,
  tintFromPixels,
} from './bookmark';
import type {
  Byline,
  HeroDescription,
  KnownPerson,
  PageSection,
  PostView,
  RawThread,
  SiblingGroup,
  SourceMark,
} from './bookmark';
import { BookCover, BookRows, ReadingControl } from './BookViews';
import { itemBooks, readingState, shortTitle, when as readWhen } from './books';
import type { Book, BookSource, ReadingState } from './books';
import './bookmark-page.css';

type Mutation = (
  operation: () => Promise<unknown>,
  id: string,
  success: string
) => Promise<RemoteItem | undefined>;

const https = (value?: string) => (value?.startsWith('https://') ? value : undefined);
const creatorName = (item: RemoteItem) =>
  (typeof item.content.creator === 'string'
    ? item.content.creator
    : item.content.creator?.name
  )?.trim() || undefined;

const tints = new Map<string, string>();

function readTint(url: string) {
  return new Promise<string>((resolve, reject) => {
    const image = new Image();
    image.crossOrigin = 'anonymous';
    image.onload = () => {
      try {
        const canvas = document.createElement('canvas');
        canvas.width = canvas.height = 32;
        const context = canvas.getContext('2d', { willReadFrequently: true });
        if (!context) throw Error('No canvas');
        context.drawImage(image, 0, 0, 32, 32);
        resolve(tintFromPixels(context.getImageData(0, 0, 32, 32).data));
      } catch (error) {
        reject(error as Error);
      }
    };
    image.onerror = () => reject(Error('Picture did not load'));
    image.src = url;
  });
}

/**
 * The page's colour. It comes from the creator's avatar, so every item from one creator looks
 * the same; an avatar with no colour, or one that cannot be read, gives the neutral near-black.
 * The item's own picture is only used when the creator has no avatar at all.
 */
function useTint(avatar?: string, picture?: string) {
  const key = avatar ?? picture ?? '';
  const [tint, setTint] = useState(() => tints.get(key) ?? NEUTRAL_TINT);
  useEffect(() => {
    const known = tints.get(key);
    setTint(known ?? NEUTRAL_TINT);
    if (known || !key) return;
    let active = true;
    // A picture that cannot be read leaves the neutral colour, and is tried again next time.
    void readTint(key).then(
      (value) => {
        tints.set(key, value);
        if (active) setTint(value);
      },
      () => {}
    );
    return () => {
      active = false;
    };
  }, [key]);
  return tint;
}

/** While a bookmark page is open the whole app, navigation included, takes its colour. */
function usePageColour(tint: string, on: boolean) {
  useLayoutEffect(() => {
    if (!on) return;
    const root = document.documentElement;
    root.dataset.bookmark = 'open';
    root.style.setProperty('--bm-tint', tint);
    return () => {
      delete root.dataset.bookmark;
      root.style.removeProperty('--bm-tint');
    };
  }, [tint, on]);
}

function plainClick(event: MouseEvent) {
  return event.button === 0 && !event.metaKey && !event.ctrlKey && !event.shiftKey && !event.altKey;
}

function Picture({ src, className }: { src?: string; className: string }) {
  const [failed, setFailed] = useState(false);
  useEffect(() => setFailed(false), [src]);
  if (!src || failed) return <span className={className + ' bm-picture--empty'} aria-hidden />;
  return <img className={className} src={src} alt="" onError={() => setFailed(true)} />;
}

/** A person's circle: their photo, or their initials when there is none or it does not load. */
function Face({ src, initials }: { src?: string; initials: string }) {
  const [failed, setFailed] = useState(false);
  useEffect(() => setFailed(false), [src]);
  if (!src || failed)
    return (
      <span className="bm-people__face" aria-hidden>
        {initials}
      </span>
    );
  return (
    <img
      className="bm-people__face bm-people__face--picture"
      src={src}
      alt=""
      onError={() => setFailed(true)}
    />
  );
}

/** Opens the People tab on what a person makes, as tapping them does on the iPhone. */
function openPerson(creator: string) {
  const url = new URL(location.href);
  url.searchParams.delete('bookmark');
  url.searchParams.set('view', 'people');
  url.searchParams.set('creator', creator);
  url.hash = '';
  history.pushState(null, '', url.pathname + url.search);
  dispatchEvent(new PopStateEvent('popstate'));
}

const marks: Record<string, string> = {
  spotify:
    'M12 0C5.4 0 0 5.4 0 12s5.4 12 12 12 12-5.4 12-12S18.66 0 12 0zm5.521 17.34c-.24.359-.66.48-1.021.24-2.82-1.74-6.36-2.101-10.561-1.141-.418.122-.779-.179-.899-.539-.12-.421.18-.78.54-.9 4.56-1.021 8.52-.6 11.64 1.32.42.18.479.659.301 1.02zm1.44-3.3c-.301.42-.841.6-1.262.3-3.239-1.98-8.159-2.58-11.939-1.38-.479.12-1.02-.12-1.14-.6-.12-.48.12-1.021.6-1.141C9.6 9.9 15 10.561 18.72 12.84c.361.181.54.78.241 1.2zm.12-3.36C15.24 8.4 8.82 8.16 5.16 9.301c-.6.179-1.2-.181-1.38-.721-.18-.601.18-1.2.72-1.381 4.26-1.26 11.28-1.02 15.721 1.621.539.3.719 1.02.419 1.56-.299.421-1.02.599-1.559.3z',
  x: 'M18.901 1.153h3.68l-8.04 9.19L24 22.846h-7.406l-5.8-7.584-6.638 7.584H.474l8.6-9.83L0 1.154h7.594l5.243 6.932ZM17.61 20.644h2.039L6.486 3.24H4.298Z',
  substack:
    'M22.539 8.242H1.46V5.406h21.08v2.836zM1.46 10.812V24L12 18.11 22.54 24V10.812H1.46zM22.54 0H1.46v2.836h21.08V0z',
};

/**
 * The platform's mark before "Open", in the pill's own one colour rather than the service's, so
 * it reads on every page colour, light and dark: YouTube, Spotify, X and Substack marks, a symbol
 * for Apple Podcasts, Overcast and Pocket Casts, and a compass for any other site.
 */
function SourceMarkIcon({ mark }: { mark: SourceMark }) {
  if (mark === 'youtube')
    return (
      <svg aria-hidden viewBox="0 0 24 24" className="bm-mark bm-mark--wide">
        <rect x="0.5" y="3.5" width="23" height="17" rx="5" fill="currentColor" />
        <path d="M9.6 8.2v7.6l6.6-3.8z" className="bm-mark__cut" />
      </svg>
    );
  const path = marks[mark];
  if (path)
    return (
      <svg aria-hidden viewBox="0 0 24 24" className="bm-mark">
        <path d={path} fill="currentColor" />
      </svg>
    );
  if (mark === 'apple-podcasts') return <Radio aria-hidden className="bm-mark" strokeWidth={2.4} />;
  if (mark === 'overcast')
    return <Cloud aria-hidden className="bm-mark" fill="currentColor" strokeWidth={2} />;
  if (mark === 'pocket-casts')
    return <AudioWaveform aria-hidden className="bm-mark" strokeWidth={2.4} />;
  return <Compass aria-hidden className="bm-mark" strokeWidth={2.4} />;
}

/**
 * The description under the hero's buttons: two muted lines. Cut short, a bold MORE ends the
 * second line over a fade into the page colour; when they fit but a fuller description exists,
 * MORE sits on its own line under them, never over the words. Open, the whole text with LESS
 * under it. One size either way (the body size); MORE and LESS are the label size.
 */
function HeroAbout({ description }: { description: HeroDescription }) {
  const [open, setOpen] = useState(false);
  const [cut, setCut] = useState(false);
  const words = useRef<HTMLParagraphElement>(null);
  useEffect(() => setOpen(false), [description.short]);
  useLayoutEffect(() => {
    const element = words.current;
    if (!element || open) return;
    const measure = () => setCut(element.scrollHeight > element.clientHeight + 1);
    measure();
    if (typeof ResizeObserver === 'undefined') return;
    const observer = new ResizeObserver(measure);
    observer.observe(element);
    return () => observer.disconnect();
  }, [open, description.short]);
  const toggle = (label: string, name: string, inline = false) => (
    <button
      type="button"
      className={
        inline ? 'bm-hero-about__toggle bm-hero-about__toggle--inline' : 'bm-hero-about__toggle'
      }
      aria-label={name}
      aria-expanded={open}
      onClick={() => setOpen((value) => !value)}
    >
      {label}
    </button>
  );
  if (open)
    return (
      <div className="bm-hero-about">
        <p className="bm-hero-about__words">{description.full ?? description.short}</p>
        {toggle('LESS', 'Show less')}
      </div>
    );
  return (
    <div className="bm-hero-about">
      <div className="bm-hero-about__cut">
        <p ref={words} className="bm-hero-about__words bm-hero-about__words--short">
          {description.short}
        </p>
        {cut && toggle('MORE', 'Show the full description', true)}
      </div>
      {!cut && description.full && toggle('MORE', 'Show the full description')}
    </div>
  );
}

/** A "More from" item's one action: save it from the feed, or mark a save finished. */
function SiblingAction({
  sibling,
  group,
  locked,
  run,
}: {
  sibling: RemoteItem;
  group: SiblingGroup['key'];
  locked: boolean;
  run: (sibling: RemoteItem, group: 'feed' | 'saved') => void;
}) {
  const name = sibling.content.title ?? 'this';
  if (group === 'finished') return null;
  const feed = group === 'feed';
  return (
    <button
      type="button"
      className="bm-pill"
      aria-label={feed ? `Save ${name}` : `Mark ${name} as finished`}
      disabled={locked}
      onClick={() => run(sibling, group)}
    >
      {feed ? <Plus aria-hidden /> : <Check aria-hidden />}
      {feed ? 'Save' : 'Finish'}
    </button>
  );
}

/**
 * One post, drawn in Zine's own style: who wrote it, its words as written, then its pictures
 * whole. A post it replies to is drawn the same way above it, quieter.
 */
function Post({ post, context }: { post: PostView; context?: boolean }) {
  return (
    <article className={context ? 'bm-post bm-post--context' : 'bm-post'}>
      <header className="bm-post__by">
        {post.avatar && <Picture src={post.avatar} className="bm-avatar" />}
        <span>
          {post.name && <strong>{post.name}</strong>}
          <span className="bm-muted">
            {[post.handle, dayLabel(post.at)].filter(Boolean).join(' · ')}
          </span>
        </span>
      </header>
      {post.headline && !context && <h1 className="bm-post__headline">{post.headline}</h1>}
      {post.text && (
        <p className="bm-post__text">
          {linkParts(post.text).map((part, index) =>
            part.href ? (
              <a key={index} href={part.href} target="_blank" rel="noopener noreferrer">
                {part.text}
              </a>
            ) : (
              part.text
            )
          )}
        </p>
      )}
      {post.pictures.length > 0 && (
        <div className="bm-post__pictures" data-count={Math.min(post.pictures.length, 4)}>
          {post.pictures.slice(0, 4).map((picture) => (
            <Picture key={picture.url} src={picture.url} className="bm-post__picture" />
          ))}
        </div>
      )}
      {post.headline && !context && (
        <p className="bm-muted bm-post__more">These are its opening lines. The rest is on X.</p>
      )}
    </article>
  );
}

/**
 * What a row in "More from" is called. Some older posts were stored with the author's name or
 * the post's address as their title; those show the post's words instead.
 */
function siblingLabel(sibling: RemoteItem, creator?: string) {
  const title = sibling.content.title?.trim();
  const usable = title && !/^https?:\/\//.test(title) && title !== creator;
  return (
    (usable ? title : sibling.content.description?.trim().split('\n')[0]) ||
    title ||
    hostOf(sibling.content.url)
  );
}

type Lists = { saved: RemoteItem[]; feed: RemoteItem[]; finished: RemoteItem[] };
const groupTitles = { saved: '', feed: 'From your feed, not saved', finished: 'Finished' };
const SHORT_LIST = { cap: 5, total: 8 };

export function BookmarkPage({
  item,
  error,
  coloured,
  api,
  busy,
  offline,
  mutation,
  setBookmarked,
  setFinished,
  setReading,
  open,
  openSheet,
  hrefFor,
}: {
  item: RemoteItem | undefined;
  error: string;
  /** Whether the page takes its colour from the creator's avatar (a setting; off by default). */
  coloured: boolean;
  api: API;
  busy: boolean;
  offline: boolean;
  mutation: Mutation;
  /** Turn the bookmark or the finished tick on or off; rejects with a message when it fails. */
  setBookmarked: (id: string, on: boolean) => Promise<void>;
  setFinished: (id: string, on: boolean) => Promise<void>;
  /** Puts a book in one of its three states; null takes it off your books. */
  setReading: (id: string, state: ReadingState | null) => Promise<void>;
  open: (id: string) => void;
  openSheet: (id: string) => void;
  hrefFor: (id: string) => string;
}) {
  const content = item?.content;
  const avatar = https(content?.creatorImageUrl);
  const picture = https(content?.thumbnail);
  // With the page colour off nothing is read from the avatar and the page keeps the app's theme.
  const tint = useTint(coloured ? avatar : undefined, coloured ? picture : undefined);
  usePageColour(tint, coloured);

  const creator = item ? creatorName(item) : undefined;
  const platform = content?.platform;
  const itemId = item?.id;
  const [lists, setLists] = useState<Lists>();
  const [known, setKnown] = useState<{
    id: string;
    people: KnownPerson[];
    byline?: Byline | null;
  }>();
  const [thread, setThread] = useState<{ id: string; value: RawThread }>();
  const [reload, setReload] = useState(0);
  const [allSiblings, setAllSiblings] = useState(false);
  const [allLinks, setAllLinks] = useState(false);
  const [note, setNote] = useState('');
  const [failure, setFailure] = useState('');
  // What the two toggles show while their change is on its way: they answer the tap at once and
  // fall back to the item's real state when the last change lands, or fails.
  const [shown, setShown] = useState<{
    bookmarked?: boolean;
    finished?: boolean;
    reading?: ReadingState | null;
  }>({});
  const queue = useRef<Promise<void>>(Promise.resolve());
  const waiting = useRef({ bookmarked: 0, finished: 0, reading: 0 });
  const [named, setNamed] = useState<{
    id: string;
    books: Book[];
    from: BookSource[];
    audiobook?: string | null;
    beside: Book[];
  }>();
  const [scrolled, setScrolled] = useState(false);
  const lead = useRef<HTMLDivElement>(null);

  useEffect(() => {
    setAllSiblings(false);
    setAllLinks(false);
    setNote('');
    setFailure('');
    setLists(undefined);
    setShown({});
    waiting.current = { bookmarked: 0, finished: 0, reading: 0 };
  }, [itemId]);

  useEffect(() => {
    if (!itemId || !creator || !platform || offline) return;
    let active = true;
    void Promise.all([
      api.byCreator(creator, platform, { completed: false, archived: false }, 30),
      api.byCreator(creator, platform, { status: 'received' }, 12),
      api.byCreator(creator, platform, { completed: true }, 12),
    ])
      .then((pages) => {
        // An API without the creator filter ignores it and returns everything; keep only matches.
        const [saved, feed, finished] = pages.map((page) =>
          page.items.filter((entry) => creatorName(entry) === creator)
        );
        if (active) setLists({ saved: saved!, feed: feed!, finished: finished! });
      })
      .catch(() => {
        // The page stands without the list; the item's own errors are reported above.
        if (active) setLists({ saved: [], feed: [], finished: [] });
      });
    return () => {
      active = false;
    };
  }, [api, itemId, creator, platform, offline, reload]);

  // The People tab's people behind the item and the people it names, as on the iPhone: they
  // bring photos, put the hosts first and open what they make.
  const personNames = (content?.entities ?? [])
    .filter((entity) => entity.kind?.trim().toLowerCase() === 'person')
    .map((entity) => entity.name)
    .slice(0, 40)
    .join('\n');
  // For something written, also who it is shown as being by: a person on their own site, else the site.
  const written = content?.type === 'article' || content?.type === 'newsletter_issue';
  useEffect(() => {
    if (!itemId || offline || (!creator && !personNames && !written)) return;
    let active = true;
    const params = new URLSearchParams();
    if (creator) params.set('creator', creator);
    if (written) params.set('item', itemId);
    for (const name of personNames ? personNames.split('\n') : []) params.append('name', name);
    void api
      .request<{ people: KnownPerson[]; byline?: Byline | null }>(
        'GET',
        '/v1/people?' + params.toString()
      )
      .then((value) => {
        if (active) setKnown({ id: itemId, people: value.people ?? [], byline: value.byline });
      })
      .catch(() => {});
    return () => {
      active = false;
    };
  }, [api, itemId, creator, personNames, written, offline]);

  // The books this save names or, for a book, the saves it came up in and the others named there.
  // Asked for after the page shows: the first time, Zine may have to read the save for them.
  const isBook = content?.type === 'book';
  useEffect(() => {
    if (!itemId || offline) return;
    let active = true;
    void (async () => {
      const found = await itemBooks(api, itemId);
      if (!active) return;
      const own = {
        id: itemId,
        books: found.books,
        from: found.from,
        audiobook: found.audiobook,
        beside: [] as Book[],
      };
      setNamed(own);
      const source = isBook ? found.from[0] : undefined;
      if (!source) return;
      const { books } = await itemBooks(api, source.itemId);
      if (active) setNamed({ ...own, beside: books.filter((book) => book.itemId !== itemId) });
    })().catch(() => {});
    return () => {
      active = false;
    };
  }, [api, itemId, isBook, offline]);

  // Some posts come with their conversation; it holds the full words, every picture and the
  // posts being replied to. The page shows the stored post until (and unless) it arrives.
  const hasThread =
    !!item && kindOf(item.content.type) === 'post' && 'thread' in item.enrichment.fields;
  useEffect(() => {
    if (!itemId || !hasThread || offline) return;
    let active = true;
    void api
      .request<{ value: RawThread }>('GET', '/v1/items/' + encodeURIComponent(itemId) + '/thread')
      .then((material) => {
        if (active) setThread({ id: itemId, value: material.value });
      })
      .catch(() => {});
    return () => {
      active = false;
    };
  }, [api, itemId, hasThread, offline]);

  // The bar at the top appears once the title and its buttons have scrolled away.
  useEffect(() => {
    const element = lead.current;
    if (!element || typeof IntersectionObserver === 'undefined') return;
    // Only once they have gone off the top: a long post starts with them below the screen.
    const observer = new IntersectionObserver(([entry]) =>
      setScrolled(!entry!.isIntersecting && entry!.boundingClientRect.top < 0)
    );
    observer.observe(element);
    return () => observer.disconnect();
  }, [itemId]);

  const everything = useMemo(
    () => (lists && itemId ? orderSiblings(lists, itemId) : []),
    [lists, itemId]
  );
  const shortList = useMemo(
    () => (lists && itemId ? orderSiblings(lists, itemId, SHORT_LIST) : []),
    [lists, itemId]
  );
  const count = (groups: typeof everything) => groups.reduce((n, g) => n + g.items.length, 0);

  if (!item || !content)
    return (
      <main className="bm" id="main-content">
        <div className="bm-top">
          <section className="bm-lead">
            {error ? (
              <p className="bm-alert" role="alert">
                {error}
              </p>
            ) : (
              <p role="status" className="bm-muted">
                Opening this save…
              </p>
            )}
          </section>
        </div>
      </main>
    );

  const kind = kindOf(content.type);
  const host = hostOf(content.url);
  const title = content.title?.trim() || host;
  const length = lengthLabel(content.durationSeconds);
  const done = shown.finished ?? !!item.progress.completedAt;
  const bookmarked = shown.bookmarked ?? isBookmarked(item);
  const state = shown.reading !== undefined ? shown.reading : readingState(item);
  const toggle = (key: 'bookmarked' | 'finished', on: boolean) =>
    change(key, on, () => (key === 'bookmarked' ? setBookmarked : setFinished)(item.id, on));
  const change = (
    key: 'bookmarked' | 'finished' | 'reading',
    value: boolean | ReadingState | null,
    send: () => Promise<void>
  ) => {
    setFailure('');
    setShown((previous) => ({ ...previous, [key]: value }));
    waiting.current[key]++;
    // One at a time and in order, so two quick taps end where the second one pointed.
    queue.current = queue.current.then(async () => {
      let problem = '';
      try {
        await send();
      } catch (error) {
        problem = error instanceof Error ? error.message : 'Changes could not be saved.';
      }
      if (--waiting.current[key] > 0 && !problem) return;
      if (problem) waiting.current[key] = 0;
      setShown((previous) => ({ ...previous, [key]: undefined }));
      if (problem) setFailure(problem);
    });
  };
  const position = item.progress.position;
  const left =
    !done && position && item.progress.unit === 'seconds' && content.durationSeconds
      ? lengthLabel(Math.max(60, content.durationSeconds - position))
      : undefined;
  const published = dayLabel(content.publishedAt);
  const kindWord = {
    video: 'Video',
    podcast: 'Podcast',
    article: 'Article',
    post: 'Post',
    book: 'Book',
  }[kind];
  const meta = [
    kindWord,
    kind === 'book' ? readWhen(state, item.progress) : undefined,
    left ? undefined : length,
    published && !(kind === 'book' && state && state !== 'want') && `Published ${published}`,
  ].filter(Boolean);
  const act = async (operation: () => Promise<unknown>, id: string, success: string) => {
    setFailure('');
    try {
      await mutation(operation, id, success);
      return true;
    } catch (problem) {
      setFailure(problem instanceof Error ? problem.message : 'Changes could not be saved.');
      return false;
    }
  };
  const locked = busy || offline;
  const label = actionLabel(platform ?? '', content.url);
  const mark = sourceMark(platform ?? '', content.url);
  // "Open" beside the platform's mark; screen readers still hear where it opens.
  const primary = (compact: boolean) => (
    <a
      className={compact ? 'bm-primary bm-primary--compact' : 'bm-primary'}
      href={content.url}
      target="_blank"
      rel="noopener noreferrer"
      aria-label={label}
    >
      <SourceMarkIcon mark={mark} />
      <span>{OPEN_TITLE}</span>
    </a>
  );
  const runSibling = (sibling: RemoteItem, group: 'feed' | 'saved') =>
    void act(
      group === 'feed'
        ? () => api.patch(sibling.id, { status: 'saved' })
        : () => api.progress(sibling.id, { completed: true }),
      sibling.id,
      group === 'feed' ? 'Saved to your Zine.' : 'Marked as finished.'
    ).then((ok) => ok && setReload((value) => value + 1));
  const openSibling = (sibling: RemoteItem) => ({
    href: hrefFor(sibling.id),
    onClick: (event: MouseEvent) => {
      if (!plainClick(event)) return;
      event.preventDefault();
      open(sibling.id);
    },
  });

  const chapters = (content.chapters ?? []).filter((chapter) => chapter.title);
  // A post's own words are on the left, so they are not repeated as a description.
  const about = kind === 'post' ? '' : aboutText(content.description);
  const fullDescription =
    about && (content.description?.trim().length ?? 0) > about.length + 2
      ? content.description!.trim()
      : undefined;
  const conversation = kind === 'post' && thread?.id === item.id ? threadPosts(thread.value) : [];
  const posts = conversation.length ? conversation : [storedPost(content, item.id)];
  const ownPost = posts.at(-1)!;
  const summary = content.summary?.trim() || undefined;
  const description = heroDescription(about, fullDescription, summary);
  // Zine's summary as "At a glance", only when the hero shows the creator's own description.
  const glance = description && !description.isSummary ? summary : undefined;
  const topics = content.topics ?? [];
  const entities = content.entities ?? [];
  const authors = (content.authors ?? []).length > 1 ? content.authors! : [];
  const mentioned = mentions(
    entities,
    creator,
    kind,
    known?.id === item.id ? known.people : [],
    authors
  );
  const personEntities = new Set([
    ...authors,
    ...entities
      .filter((entity) => entity.kind?.trim().toLowerCase() === 'person')
      .map((entity) => entity.name),
  ]);
  const people = mentioned.filter(
    (mention) => mention.personId || personEntities.has(mention.name)
  ).length;
  const links = episodeLinks(content.description);
  const shownLinks = allLinks ? links : links.slice(0, 8);
  const groups = allSiblings ? everything : shortList;
  const hasSiblings = count(everything) > 0;
  // Until the list has loaded, keep its place for anything that could have one.
  const expectSiblings = hasSiblings || (!lists && !!creator && !!platform && !offline);
  const ownNamed = named?.id === item.id ? named : undefined;
  const sections = pageSections({
    chapters: chapters.length > 1,
    siblings: expectSiblings,
    links: links.length > 1,
    glance: !!glance,
    topics: topics.length > 0,
    mentions: mentioned.length > 0,
    books: ownNamed?.books.length
      ? kind === 'article' || kind === 'post'
        ? 'side'
        : 'band'
      : false,
    cameFrom: !!ownNamed?.from.length,
    booksBeside: !!ownNamed?.beside.length,
  });
  const byline = shownByline(known?.id === item.id ? known.byline : undefined, creator, avatar);
  const moreFrom = `More from ${creator ?? host}`;
  const siblingMeta = (sibling: RemoteItem) => {
    const when = dayLabel(sibling.savedAt ?? sibling.content.publishedAt);
    return [
      lengthLabel(sibling.content.durationSeconds),
      when && (sibling.savedAt ? `Saved ${when}` : when),
    ]
      .filter(Boolean)
      .join(' · ');
  };

  async function addNote(event: FormEvent) {
    event.preventDefault();
    const text = note.trim();
    if (!text) return;
    if (await act(() => api.note(item!.id, text), item!.id, 'Note saved to Zine.')) setNote('');
  }

  const section = (part: PageSection): ReactNode => {
    switch (part) {
      case 'chapters':
        return (
          <section key={part} className="bm-section">
            <h2 className="bm-heading">Chapters</h2>
            <ol className="bm-chapters">
              {chapters.map((chapter) => {
                const href = chapterUrl(content.url, platform ?? '', chapter.startSeconds);
                const row = (
                  <>
                    <span className="bm-chapters__time">{chapterStamp(chapter.startSeconds)}</span>
                    <span className="bm-chapters__title">{chapter.title}</span>
                  </>
                );
                return (
                  <li key={chapter.startSeconds + chapter.title}>
                    {href ? (
                      <a href={href} target="_blank" rel="noopener noreferrer">
                        {row}
                      </a>
                    ) : (
                      <span>{row}</span>
                    )}
                  </li>
                );
              })}
            </ol>
          </section>
        );
      case 'siblings':
        return (
          <section key={part} className="bm-section bm-siblings" aria-busy={!lists}>
            <h2 className="bm-heading">{moreFrom}</h2>
            {groups.map((group) => (
              <div key={group.key} className="bm-group">
                {groupTitles[group.key] && <h3>{groupTitles[group.key]}</h3>}
                <ul className="bm-rows">
                  {group.items.map((sibling) => {
                    const siblingKind = kindOf(sibling.content.type);
                    const when = siblingMeta(sibling);
                    return (
                      <li key={sibling.id} data-finished={group.key === 'finished'}>
                        <div className="bm-row__text">
                          <a {...openSibling(sibling)}>
                            {/* The title is read first; the date line is drawn above it. */}
                            <strong>{siblingLabel(sibling, creator)}</strong>
                            {when && <span>{when}</span>}
                          </a>
                          <SiblingAction
                            sibling={sibling}
                            group={group.key}
                            locked={locked}
                            run={runSibling}
                          />
                        </div>
                        {siblingKind !== 'post' && (
                          <a {...openSibling(sibling)} tabIndex={-1} aria-hidden>
                            <Picture
                              src={https(sibling.content.thumbnail)}
                              className={`bm-row__picture bm-row__picture--${siblingKind}`}
                            />
                          </a>
                        )}
                      </li>
                    );
                  })}
                </ul>
              </div>
            ))}
            {count(everything) > count(shortList) && (
              <button
                type="button"
                className="bm-outline"
                onClick={() => setAllSiblings((value) => !value)}
              >
                {allSiblings ? 'Show fewer' : `Show all ${count(everything)}`}
              </button>
            )}
          </section>
        );
      case 'links':
        return (
          <section key={part} className="bm-section">
            <h2 className="bm-heading">Links from the description</h2>
            <ul className="bm-links">
              {shownLinks.map((link) => (
                <li key={link.url}>
                  <a href={link.url} target="_blank" rel="noopener noreferrer">
                    <strong>{link.label}</strong>
                    <span>{link.host}</span>
                  </a>
                </li>
              ))}
            </ul>
            {links.length > 8 && (
              <button
                type="button"
                className="bm-outline"
                onClick={() => setAllLinks((value) => !value)}
              >
                {allLinks ? 'Show fewer' : `Show all ${links.length} links`}
              </button>
            )}
          </section>
        );
      case 'glance':
        return (
          <section key={part} className="bm-section">
            <h2 className="bm-heading">At a glance</h2>
            <p className="bm-prose">{glance}</p>
          </section>
        );
      case 'topics':
        return (
          <section key={part} className="bm-section">
            <h2 className="bm-heading">Topics</h2>
            <ul className="bm-chips" aria-label="Topics">
              {topics.map((topic) => (
                <li key={topic}>{topic}</li>
              ))}
            </ul>
          </section>
        );
      case 'people':
        return (
          <section key={part} className="bm-section bm-section--wide">
            <h2 className="bm-heading">
              {mentionsHeading(people, mentioned.length - people, kind)}
            </h2>
            <ul className="bm-people">
              {mentioned.map((mention) => {
                const picture = mention.imageUrl ?? (mention.isCreator ? avatar : undefined);
                const body = (
                  <>
                    <Face src={picture} initials={mention.initials} />
                    <span className="bm-people__name">{mention.name}</span>
                    <span className="bm-people__role">{mention.role}</span>
                  </>
                );
                return (
                  <li key={mention.personId ?? mention.name}>
                    {mention.opens ? (
                      <button
                        type="button"
                        className="bm-people__open"
                        onClick={() => openPerson(mention.opens!)}
                      >
                        {body}
                      </button>
                    ) : (
                      body
                    )}
                  </li>
                );
              })}
            </ul>
          </section>
        );
      case 'siblingCards':
        return (
          <section key={part} className="bm-section bm-section--wide" aria-busy={!lists}>
            <h2 className="bm-heading">{moreFrom}</h2>
            <ul className="bm-cards">
              {everything.flatMap((group) =>
                group.items.map((sibling) => {
                  const siblingKind = kindOf(sibling.content.type);
                  const when = siblingMeta(sibling);
                  return (
                    <li key={sibling.id} data-finished={group.key === 'finished'}>
                      <a {...openSibling(sibling)}>
                        <Picture
                          src={https(sibling.content.thumbnail)}
                          className={`bm-card__picture bm-card__picture--${siblingKind}`}
                        />
                        <strong>{siblingLabel(sibling, creator)}</strong>
                        {when && <span>{when}</span>}
                      </a>
                      <SiblingAction
                        sibling={sibling}
                        group={group.key}
                        locked={locked}
                        run={runSibling}
                      />
                    </li>
                  );
                })
              )}
            </ul>
          </section>
        );
      case 'books':
      case 'booksBeside': {
        const beside = part === 'booksBeside';
        const source = beside ? ownNamed?.from[0]?.itemId : item.id;
        return (
          <section key={part} className="bm-section">
            <h2 className="bm-heading">{beside ? 'Named beside it' : 'Books'}</h2>
            <BookRows
              api={api}
              books={(beside ? ownNamed?.beside : ownNamed?.books) ?? []}
              from={source}
              disabled={locked}
              link={(id, children) => (
                <a
                  className="book-rows__book"
                  href={hrefFor(id)}
                  onClick={(event) => {
                    if (!plainClick(event)) return;
                    event.preventDefault();
                    open(id);
                  }}
                >
                  {children}
                </a>
              )}
              changed={(book) => {
                const moved = (list: Book[]) =>
                  list.map((entry) => (entry.id === book.id ? book : entry));
                setNamed(
                  (current) =>
                    current && {
                      ...current,
                      books: moved(current.books),
                      beside: moved(current.beside),
                    }
                );
              }}
            />
          </section>
        );
      }
      case 'cameFrom':
        return (
          <section key={part} className="bm-section">
            <h2 className="bm-heading">Where it came up</h2>
            <ul className="book-from">
              {ownNamed?.from.map((source) => (
                <li key={source.itemId}>
                  <a
                    href={hrefFor(source.itemId)}
                    onClick={(event) => {
                      if (!plainClick(event)) return;
                      event.preventDefault();
                      open(source.itemId);
                    }}
                  >
                    <strong>{source.title ?? 'A save'}</strong>
                    {source.creator && <span>{source.creator}</span>}
                  </a>
                </li>
              ))}
            </ul>
          </section>
        );
      case 'notes':
        return (
          <section key={part} className="bm-section bm-notes-section">
            <h2 className="bm-heading">Your notes</h2>
            {item.context.length > 0 ? (
              <ul className="bm-notes">
                {item.context.map((entry) => (
                  <li key={entry.id}>
                    <p>{entry.text}</p>
                    {entry.origin === 'inferred' && <span className="bm-muted">Added by Zine</span>}
                  </li>
                ))}
              </ul>
            ) : (
              <p className="bm-muted">
                Nothing yet. A line about why you kept this helps you find it later.
              </p>
            )}
            <form className="bm-note" onSubmit={(event) => void addNote(event)}>
              <label className="sr-only" htmlFor="bookmark-note">
                Add a thought for later
              </label>
              <textarea
                id="bookmark-note"
                rows={2}
                maxLength={20000}
                placeholder="Add a thought for later"
                value={note}
                disabled={locked}
                onChange={(event) => setNote(event.target.value)}
              />
              <button type="submit" className="bm-outline" disabled={locked || !note.trim()}>
                {busy ? 'Saving…' : 'Keep this note'}
              </button>
            </form>
          </section>
        );
    }
  };

  return (
    <main className="bm" id="main-content" data-kind={kind}>
      <header className="bm-bar" data-shown={scrolled} inert={!scrolled}>
        {kind !== 'post' && (
          <Picture src={picture} className={`bm-bar__picture bm-bar__picture--${kind}`} />
        )}
        <div className="bm-bar__text">
          <strong>{title}</strong>
          <span>{[byline?.name, left ? `${left} left` : length].filter(Boolean).join(' · ')}</span>
        </div>
        {primary(true)}
        <button
          type="button"
          className="bm-round"
          aria-label="More actions"
          onClick={() => openSheet(item.id)}
        >
          <Ellipsis aria-hidden />
        </button>
      </header>

      <div className="bm-top">
        <button
          type="button"
          className="bm-round bm-more"
          aria-label="More actions"
          onClick={() => openSheet(item.id)}
        >
          <Ellipsis aria-hidden />
        </button>
        <section className="bm-lead">
          {kind === 'post' ? (
            <div className="bm-posts">
              {!ownPost.headline && <h1 className="sr-only">Post by {creator ?? host}</h1>}
              {posts.map((post) => (
                <Post key={post.id} post={post} context={post !== ownPost} />
              ))}
            </div>
          ) : (
            <>
              {kind === 'book' ? (
                <div className="bm-book">
                  {picture && (
                    <span
                      className="bm-book__glow"
                      aria-hidden
                      style={{ backgroundImage: `url(${JSON.stringify(picture)})` }}
                    />
                  )}
                  <BookCover title={title} author={creator} src={picture} />
                </div>
              ) : picture ? (
                <div className={`bm-art bm-art--${kind}`}>
                  <Picture src={picture} className="bm-picture" />
                </div>
              ) : null}
              <div className="bm-heading-block">
                <h1 className="bm-title">{kind === 'book' ? shortTitle(title) : title}</h1>
                {byline && (
                  <p className="bm-creator">
                    {byline.imageUrl && <Picture src={byline.imageUrl} className="bm-avatar" />}
                    <span>{byline.name}</span>
                  </p>
                )}
                {(left || meta.length > 0) && (
                  <p className="bm-meta">
                    {left && <span className="bm-left">{left} left</span>}
                    {left && meta.length ? ' · ' : ''}
                    {meta.join(' · ')}
                  </p>
                )}
              </div>
            </>
          )}
          {kind === 'book' ? (
            <div ref={lead} className="bm-book-actions">
              <ReadingControl
                state={state}
                wasStarted={!!item.progress.startedAt}
                disabled={offline}
                move={(next) => change('reading', next, () => setReading(item.id, next))}
              />
              <div className="bm-book-links">
                {ownNamed?.audiobook?.startsWith('https://open.spotify.com/') && (
                  <a
                    className="bm-book-open bm-book-open--app"
                    href={ownNamed.audiobook}
                    target="_blank"
                    rel="noopener noreferrer"
                  >
                    Listen on Spotify ↗
                  </a>
                )}
                <a
                  className="bm-book-open"
                  href={content.url}
                  target="_blank"
                  rel="noopener noreferrer"
                >
                  {label} ↗
                </a>
              </div>
            </div>
          ) : (
            <div className="bm-actions" ref={lead}>
              <button
                type="button"
                className="bm-round bm-round--large"
                aria-label={bookmarked ? 'Saved. Tap to archive' : 'Save'}
                aria-pressed={bookmarked}
                disabled={offline}
                onClick={() => toggle('bookmarked', !bookmarked)}
              >
                <Bookmark aria-hidden fill={bookmarked ? 'currentColor' : 'none'} />
              </button>
              {primary(false)}
              <button
                type="button"
                className="bm-round bm-round--large"
                aria-label={done ? 'Mark as not finished' : 'Mark as finished'}
                aria-pressed={done}
                disabled={offline || !(item.status === 'saved' || bookmarked)}
                onClick={() => toggle('finished', !done)}
              >
                <Check aria-hidden />
              </button>
            </div>
          )}
          {(failure || error) && (
            <p className="bm-alert" role="alert">
              {failure || error}
            </p>
          )}
          {description && <HeroAbout description={description} />}
        </section>

        <div className="bm-side">{sections.side.map(section)}</div>
      </div>

      <div className="bm-below">{sections.band.map(section)}</div>
    </main>
  );
}
