import { useEffect, useLayoutEffect, useMemo, useRef, useState } from 'react';
import type { FormEvent, MouseEvent, ReactNode } from 'react';
import { ArrowUpRight, Bookmark, Check, Ellipsis, Play, Plus } from 'lucide-react';
import type { API, RemoteItem } from './live-api';
import {
  NEUTRAL_TINT,
  aboutText,
  actionLabel,
  chapterStamp,
  chapterUrl,
  dayLabel,
  episodeLinks,
  isBookmarked,
  hostOf,
  initials,
  kindOf,
  lengthLabel,
  linkParts,
  orderSiblings,
  storedPost,
  threadPosts,
  tintFromPixels,
} from './bookmark';
import type { PostView, RawThread } from './bookmark';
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

const marks: Record<string, string> = {
  spotify:
    'M12 0C5.4 0 0 5.4 0 12s5.4 12 12 12 12-5.4 12-12S18.66 0 12 0zm5.521 17.34c-.24.359-.66.48-1.021.24-2.82-1.74-6.36-2.101-10.561-1.141-.418.122-.779-.179-.899-.539-.12-.421.18-.78.54-.9 4.56-1.021 8.52-.6 11.64 1.32.42.18.479.659.301 1.02zm1.44-3.3c-.301.42-.841.6-1.262.3-3.239-1.98-8.159-2.58-11.939-1.38-.479.12-1.02-.12-1.14-.6-.12-.48.12-1.021.6-1.141C9.6 9.9 15 10.561 18.72 12.84c.361.181.54.78.241 1.2zm.12-3.36C15.24 8.4 8.82 8.16 5.16 9.301c-.6.179-1.2-.181-1.38-.721-.18-.601.18-1.2.72-1.381 4.26-1.26 11.28-1.02 15.721 1.621.539.3.719 1.02.419 1.56-.299.421-1.02.599-1.559.3z',
  x: 'M18.901 1.153h3.68l-8.04 9.19L24 22.846h-7.406l-5.8-7.584-6.638 7.584H.474l8.6-9.83L0 1.154h7.594l5.243 6.932ZM17.61 20.644h2.039L6.486 3.24H4.298Z',
  substack:
    'M22.539 8.242H1.46V5.406h21.08v2.836zM1.46 10.812V24L12 18.11 22.54 24V10.812H1.46zM22.54 0H1.46v2.836h21.08V0z',
};

/**
 * The mark of the service the main button opens, in the button's own one colour rather than the
 * service's. Anything without a mark of its own gets a play triangle or an arrow.
 */
function SourceMark({ platform, playable }: { platform: string; playable: boolean }) {
  if (platform === 'youtube')
    return (
      <svg aria-hidden viewBox="0 0 24 24" className="bm-mark bm-mark--wide">
        <rect x="0.5" y="3.5" width="23" height="17" rx="5" fill="currentColor" />
        <path d="M9.6 8.2v7.6l6.6-3.8z" className="bm-mark__cut" />
      </svg>
    );
  const mark = marks[platform];
  if (mark)
    return (
      <svg aria-hidden viewBox="0 0 24 24" className="bm-mark">
        <path d={mark} fill="currentColor" />
      </svg>
    );
  return playable ? <Play aria-hidden fill="currentColor" /> : <ArrowUpRight aria-hidden />;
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
  const [thread, setThread] = useState<{ id: string; value: RawThread }>();
  const [reload, setReload] = useState(0);
  const [allSiblings, setAllSiblings] = useState(false);
  const [fullAbout, setFullAbout] = useState(false);
  const [allLinks, setAllLinks] = useState(false);
  const [note, setNote] = useState('');
  const [failure, setFailure] = useState('');
  // What the two toggles show while their change is on its way: they answer the tap at once and
  // fall back to the item's real state when the last change lands, or fails.
  const [shown, setShown] = useState<{ bookmarked?: boolean; finished?: boolean }>({});
  const queue = useRef<Promise<void>>(Promise.resolve());
  const waiting = useRef({ bookmarked: 0, finished: 0 });
  const [scrolled, setScrolled] = useState(false);
  const lead = useRef<HTMLDivElement>(null);

  useEffect(() => {
    setAllSiblings(false);
    setFullAbout(false);
    setAllLinks(false);
    setNote('');
    setFailure('');
    setLists(undefined);
    setShown({});
    waiting.current = { bookmarked: 0, finished: 0 };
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
  const toggle = (key: 'bookmarked' | 'finished', on: boolean) => {
    const id = item.id;
    setFailure('');
    setShown((previous) => ({ ...previous, [key]: on }));
    waiting.current[key]++;
    // One at a time and in order, so two quick taps end where the second one pointed.
    queue.current = queue.current.then(async () => {
      let problem = '';
      try {
        await (key === 'bookmarked' ? setBookmarked : setFinished)(id, on);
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
  const kindWord = { video: 'Video', podcast: 'Podcast', article: 'Article', post: 'Post' }[kind];
  const meta = [kindWord, left ? undefined : length, published && `Published ${published}`].filter(
    Boolean
  );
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
  const primary = (compact: boolean) => (
    <a
      className={compact ? 'bm-primary bm-primary--compact' : 'bm-primary'}
      href={content.url}
      target="_blank"
      rel="noopener noreferrer"
    >
      <SourceMark platform={platform ?? ''} playable={kind === 'video' || kind === 'podcast'} />
      <span>
        {label.split(' ')[0]}
        {!compact && label.includes(' ') && label.slice(label.indexOf(' '))}
      </span>
    </a>
  );
  const moreButton = (
    <button
      type="button"
      className="bm-round"
      aria-label="More actions"
      onClick={() => openSheet(item.id)}
    >
      <Ellipsis aria-hidden />
    </button>
  );

  const chapters = (content.chapters ?? []).filter((chapter) => chapter.title);
  // A post's own words are on the left, so they are not repeated as a description.
  const about = kind === 'post' ? '' : aboutText(content.description);
  const conversation = kind === 'post' && thread?.id === item.id ? threadPosts(thread.value) : [];
  const posts = conversation.length ? conversation : [storedPost(content, item.id)];
  const ownPost = posts.at(-1)!;
  const summary = content.summary?.trim();
  const topics = content.topics ?? [];
  const people = (content.entities ?? []).filter((entity) => entity.kind === 'person');
  const mentioned = (content.entities ?? []).filter((entity) => entity.kind !== 'person');
  const links = episodeLinks(content.description);
  const shownLinks = allLinks ? links : links.slice(0, 8);
  const fromSubscription = item.occurrences?.some((entry) => entry.route === 'subscription');
  const savedOn = dayLabel(item.savedAt);
  const groups = allSiblings ? everything : shortList;
  const hasSiblings = count(everything) > 0;
  // Until the list has loaded, keep its place for anything that could have one.
  const expectSiblings = hasSiblings || (!lists && !!creator && !offline);

  // A post beside a "More from" list already has Zine's summary under its buttons.
  const summaryShown = kind === 'post' && expectSiblings;
  const aboutBlock = (heading: ReactNode) =>
    about || (summary && !summaryShown) || topics.length ? (
      <section className="bm-section">
        {heading}
        {about ? (
          <>
            <p className={fullAbout ? 'bm-prose bm-prose--full' : 'bm-prose'}>
              {fullAbout ? content.description?.trim() : about}
            </p>
            {content.description && content.description.trim().length > about.length + 2 && (
              <button
                type="button"
                className="bm-text-button"
                onClick={() => setFullAbout((value) => !value)}
              >
                {fullAbout ? 'Show less' : 'Show the full description'}
              </button>
            )}
          </>
        ) : (
          summary && !summaryShown && <p className="bm-prose">{summary}</p>
        )}
        {topics.length > 0 && (
          <ul className="bm-chips" aria-label="Topics">
            {topics.map((topic) => (
              <li key={topic}>{topic}</li>
            ))}
          </ul>
        )}
      </section>
    ) : null;

  async function addNote(event: FormEvent) {
    event.preventDefault();
    const text = note.trim();
    if (!text) return;
    if (await act(() => api.note(item!.id, text), item!.id, 'Note saved to Zine.')) setNote('');
  }

  return (
    <main className="bm" id="main-content" data-kind={kind}>
      <header className="bm-bar" data-shown={scrolled} inert={!scrolled}>
        {kind !== 'post' && (
          <Picture src={picture} className={`bm-bar__picture bm-bar__picture--${kind}`} />
        )}
        <div className="bm-bar__text">
          <strong>{title}</strong>
          <span>{[creator, left ? `${left} left` : length].filter(Boolean).join(' · ')}</span>
        </div>
        {primary(true)}
        {moreButton}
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
              {picture && <Picture src={picture} className={`bm-picture bm-picture--${kind}`} />}
              <h1 className="bm-title">{title}</h1>
              <div className="bm-creator">
                {avatar && <Picture src={avatar} className="bm-avatar" />}
                <span>
                  {creator && <strong>{creator}</strong>}
                  <span className="bm-muted">
                    {left && <span className="bm-left">{left} left</span>}
                    {left && meta.length ? ' · ' : ''}
                    {meta.join(' · ')}
                  </span>
                </span>
              </div>
            </>
          )}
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
          {(failure || error) && (
            <p className="bm-alert" role="alert">
              {failure || error}
            </p>
          )}
          {summary && expectSiblings && <p className="bm-summary">{summary}</p>}
        </section>

        <section className="bm-side" aria-busy={!lists && expectSiblings}>
          {expectSiblings ? (
            <>
              <h2 className="bm-heading">More from {creator}</h2>
              {groups.map((group) => (
                <div key={group.key} className="bm-group">
                  {groupTitles[group.key] && <h3>{groupTitles[group.key]}</h3>}
                  <ul className="bm-rows">
                    {group.items.map((sibling) => {
                      const siblingKind = kindOf(sibling.content.type);
                      const when = dayLabel(sibling.savedAt ?? sibling.content.publishedAt);
                      return (
                        <li key={sibling.id} data-finished={group.key === 'finished'}>
                          <a
                            href={hrefFor(sibling.id)}
                            onClick={(event) => {
                              if (!plainClick(event)) return;
                              event.preventDefault();
                              open(sibling.id);
                            }}
                          >
                            {siblingKind !== 'post' && (
                              <Picture
                                src={https(sibling.content.thumbnail)}
                                className={`bm-row__picture bm-row__picture--${siblingKind}`}
                              />
                            )}
                            <span className="bm-row__text">
                              <strong>{siblingLabel(sibling, creator)}</strong>
                              <span>
                                {[
                                  lengthLabel(sibling.content.durationSeconds),
                                  when && (sibling.savedAt ? `Saved ${when}` : when),
                                ]
                                  .filter(Boolean)
                                  .join(' · ')}
                              </span>
                            </span>
                          </a>
                          {group.key === 'feed' && (
                            <button
                              type="button"
                              className="bm-round bm-round--line"
                              aria-label={`Save ${sibling.content.title ?? 'this'}`}
                              disabled={locked}
                              onClick={() =>
                                void act(
                                  () => api.patch(sibling.id, { status: 'saved' }),
                                  sibling.id,
                                  'Saved to your Zine.'
                                ).then((ok) => ok && setReload((value) => value + 1))
                              }
                            >
                              <Plus aria-hidden />
                            </button>
                          )}
                          {group.key === 'saved' && (
                            <button
                              type="button"
                              className="bm-round bm-round--line"
                              aria-label={`Mark ${sibling.content.title ?? 'this'} as finished`}
                              disabled={locked}
                              onClick={() =>
                                void act(
                                  () => api.progress(sibling.id, { completed: true }),
                                  sibling.id,
                                  'Marked as finished.'
                                ).then((ok) => ok && setReload((value) => value + 1))
                              }
                            >
                              <Check aria-hidden />
                            </button>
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
            </>
          ) : (
            // Nothing else from this creator: the column holds what the item is about instead.
            <>
              {summary && about && (
                <section className="bm-section">
                  <h2 className="bm-heading">At a glance</h2>
                  <p className="bm-prose">{summary}</p>
                </section>
              )}
              {aboutBlock(<h2 className="bm-heading">{about ? 'About' : 'At a glance'}</h2>)}
            </>
          )}
        </section>
      </div>

      <div className="bm-below">
        <div className="bm-column">
          {chapters.length > 1 && (
            <section className="bm-section">
              <h2 className="bm-heading">Chapters</h2>
              <ol className="bm-chapters">
                {chapters.map((chapter) => {
                  const href = chapterUrl(content.url, platform ?? '', chapter.startSeconds);
                  const row = (
                    <>
                      <span className="bm-chapters__time">
                        {chapterStamp(chapter.startSeconds)}
                      </span>
                      <span>{chapter.title}</span>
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
          )}

          {expectSiblings &&
            aboutBlock(
              <h2 className="bm-heading">
                {kind === 'video' || kind === 'podcast'
                  ? 'About this episode'
                  : kind === 'post'
                    ? 'Topics'
                    : 'About'}
              </h2>
            )}

          {(people.length > 0 || mentioned.length > 0) && (
            <section className="bm-section">
              <h2 className="bm-heading">People and things mentioned</h2>
              {people.length > 0 && (
                <ul className="bm-people">
                  {people.map((person) => (
                    <li key={person.name}>
                      <span className="bm-people__face" aria-hidden>
                        {initials(person.name)}
                      </span>
                      {person.name}
                    </li>
                  ))}
                </ul>
              )}
              {mentioned.length > 0 && (
                <ul className="bm-chips">
                  {mentioned.map((entity) => (
                    <li key={entity.name}>{entity.name}</li>
                  ))}
                </ul>
              )}
            </section>
          )}

          {links.length > 1 && (
            <section className="bm-section">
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
          )}

          <section className="bm-section">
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

          <footer className="bm-foot">
            <span className="bm-muted">
              {[
                fromSubscription && creator && `Arrived from your ${creator} subscription`,
                item.status === 'saved'
                  ? savedOn && `Saved ${savedOn}`
                  : item.status === 'received'
                    ? 'In your inbox, not saved'
                    : 'Dismissed',
                item.archived && 'Archived',
                done && 'Finished',
              ]
                .filter(Boolean)
                .join(' · ')}
            </span>
            <a href={content.url} target="_blank" rel="noopener noreferrer">
              {host}
              <ArrowUpRight aria-hidden />
            </a>
          </footer>
        </div>
      </div>
    </main>
  );
}
