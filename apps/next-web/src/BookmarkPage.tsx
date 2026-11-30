import { useEffect, useLayoutEffect, useMemo, useRef, useState } from 'react';
import type { FormEvent, MouseEvent, ReactNode } from 'react';
import { ArrowUpRight, Check, ChevronLeft, Ellipsis, Play, Plus } from 'lucide-react';
import type { API, RemoteItem } from './live-api';
import {
  NEUTRAL_TINT,
  aboutText,
  actionLabel,
  chapterStamp,
  chapterUrl,
  dayLabel,
  episodeLinks,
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
function usePageColour(tint: string) {
  useLayoutEffect(() => {
    const root = document.documentElement;
    root.dataset.bookmark = 'open';
    root.style.setProperty('--bm-tint', tint);
    return () => {
      delete root.dataset.bookmark;
      root.style.removeProperty('--bm-tint');
    };
  }, [tint]);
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
  api,
  busy,
  offline,
  mutation,
  back,
  open,
  openSheet,
  hrefFor,
}: {
  item: RemoteItem | undefined;
  error: string;
  api: API;
  busy: boolean;
  offline: boolean;
  mutation: Mutation;
  back: () => void;
  open: (id: string) => void;
  openSheet: (id: string) => void;
  hrefFor: (id: string) => string;
}) {
  const content = item?.content;
  const avatar = https(content?.creatorImageUrl);
  const picture = https(content?.thumbnail);
  const tint = useTint(avatar, picture);
  usePageColour(tint);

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
  const [scrolled, setScrolled] = useState(false);
  const lead = useRef<HTMLDivElement>(null);

  useEffect(() => {
    setAllSiblings(false);
    setFullAbout(false);
    setAllLinks(false);
    setNote('');
    setFailure('');
    setLists(undefined);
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

  const backButton = (
    <button type="button" className="bm-round" aria-label="Back" onClick={back}>
      <ChevronLeft aria-hidden />
    </button>
  );

  if (!item || !content)
    return (
      <main className="bm" id="main-content">
        <div className="bm-top">
          <section className="bm-lead">
            {backButton}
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
  const done = !!item.progress.completedAt;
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
  const primary = (compact: boolean) => (
    <a
      className={compact ? 'bm-primary bm-primary--compact' : 'bm-primary'}
      href={content.url}
      target="_blank"
      rel="noopener noreferrer"
    >
      {kind === 'video' || kind === 'podcast' ? (
        <Play aria-hidden fill="currentColor" />
      ) : (
        <ArrowUpRight aria-hidden />
      )}
      {compact
        ? actionLabel(kind, platform ?? '', content.url).split(' ')[0]
        : actionLabel(kind, platform ?? '', content.url)}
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
        {backButton}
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
        <section className="bm-lead">
          {backButton}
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
            {primary(false)}
            {item.status === 'saved' ? (
              <button
                type="button"
                className="bm-round bm-round--large"
                aria-label={done ? 'Mark as not finished' : 'Mark as finished'}
                aria-pressed={done}
                disabled={locked}
                onClick={() =>
                  void act(
                    () => api.progress(item.id, { completed: !done }),
                    item.id,
                    done ? 'Marked as not finished.' : 'Marked as finished.'
                  )
                }
              >
                <Check aria-hidden />
              </button>
            ) : (
              <button
                type="button"
                className="bm-outline"
                disabled={locked}
                onClick={() =>
                  void act(
                    () => api.patch(item.id, { status: 'saved' }),
                    item.id,
                    'Saved to your Zine.'
                  )
                }
              >
                <Plus aria-hidden />
                Save
              </button>
            )}
            <button
              type="button"
              className="bm-round bm-round--large"
              aria-label="More actions"
              onClick={() => openSheet(item.id)}
            >
              <Ellipsis aria-hidden />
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
