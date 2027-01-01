import { z } from 'zod4';
import { tokenInputSchema } from './access';
import { itemShareSchema } from './item-shares';
import { tokenScopes } from './permissions';
import { alertSchema } from './operations';
import { eventSchema, webhookSchema, webhookInputSchema, webhookPatchSchema } from './events';
import { authorizationCodeSchema, googleCredentialSchema } from './connections';
import { importSettingsSchema } from './imports';
import { bookSaveSchema, readingStates } from './books';
import { saveSchema, patchItemSchema, progressSchema } from './items';
import { activityBatchSchema, openContextSchema } from './activity';
import { deviceSchema } from './push';
import { savePreviewSchema } from './save-preview';
import { homeDraftInputSchema, homePublishSchema } from './home';
import {
  inviteClaimSchema,
  zineCreateSchema,
  zinePublishSchema,
  zineSectionSchema,
  zineUpdateSchema,
} from './zines';
import { ITEM_ORDERS, ITEM_SORTS, searchSchema } from './query';
import {
  contextSchema,
  annotationSchema,
  collectionSchema,
  collectionNoteSchema,
} from './personal';
import { contributionSchema, fieldValueSchemas } from './enrichment';
import { readerBlocksSchema } from './reader';
import { subscribeSchema, subscriptionFiltersSchema } from './subscriptions';
import { relationshipSchema, relationshipUpdateSchema } from './relationships';
import { reconciliationSchema } from './reconciliation';
const importSchema = z.object({
  id: z.string(),
  provider: z.enum(['spotify', 'youtube', 'x']),
  target: z.string(),
  status: z.enum(['active', 'paused', 'reauthorization_required']),
  backfill: z.enum(['none', 'pending', 'done']),
  importedCount: z.number().int(),
  lastSuccessAt: z.string().nullable(),
  lastErrorCode: z.string().nullable(),
  nextPollAt: z.string(),
  createdAt: z.string(),
});

type Json = Record<string, unknown>;
const nullableString = z.string().nullable();
const zineSummary = z.object({
  id: z.string(),
  title: z.string(),
  intro: z.string().nullable(),
  itemCount: z.number().int(),
  sectionCount: z.number().int(),
  coverItemIds: z.array(z.string()),
  published: z
    .object({ publishedAt: z.string(), slug: z.string().nullable(), url: z.string().nullable() })
    .nullable(),
  createdAt: z.string(),
  updatedAt: z.string(),
});
const context = z.object({
  id: z.string(),
  text: z.string(),
  origin: z.enum(['explicit', 'experience', 'inferred']),
  contributor: z.string().optional(),
  createdAt: z.string().optional(),
  updatedAt: z.string().optional(),
});
const progress = z.object({
  position: z.number().nullable(),
  unit: nullableString,
  completedAt: nullableString,
  startedAt: nullableString.optional(),
  updatedAt: nullableString.optional(),
});
const book = z.object({
  id: z.string(),
  title: z.string(),
  author: z.string(),
  cover: nullableString,
  url: z.string(),
  publishedAt: nullableString,
  description: nullableString,
  itemId: nullableString,
  state: z.enum(readingStates).nullable(),
});
const postFacts = z.object({
  handle: z.string().optional(),
  text: z.string().optional(),
  headline: z.string().optional(),
  article: z.string().optional(),
  media: z
    .object({
      kind: z.enum(['video', 'photo']),
      durationSeconds: z.number().optional(),
      width: z.number().optional(),
      height: z.number().optional(),
    })
    .optional(),
});
const item = z.object({
  id: z.string(),
  status: z.enum(['saved', 'received', 'dismissed']),
  archived: z.boolean(),
  createdAt: z.string(),
  savedAt: nullableString,
  ingestedAt: nullableString,
  updatedAt: z.string(),
  revision: z.number().int(),
  content: z
    .object({
      id: z.string(),
      url: z.string(),
      platform: z.string(),
      type: z.string(),
      title: z.string().optional(),
      creatorImageUrl: z.url().optional(),
      /** The people `creator` names, when it names two or more. */
      authors: z.array(z.string()).optional(),
      /** Who a written item is shown as being by, when not its creator line (docs/people.md). */
      byline: z
        .object({
          kind: z.enum(['person', 'site']),
          name: z.string(),
          imageUrl: nullableString,
          personId: nullableString,
        })
        .optional(),
      description: z.string().optional(),
      summary: z.string().optional(),
      durationSeconds: z.number().optional(),
      /** Single-item read only: the opening paragraphs of a retained article. */
      preview: z.string().optional(),
      /** Single-item read only: minutes to read a fully retained article. */
      readMinutes: z.number().int().positive().optional(),
      /** Home cards, and lists read with `include=post`: what a post is drawn from. */
      post: postFacts.optional(),
    })
    .passthrough(),
  context: z.array(context),
  tags: z.array(z.string()),
  collectionIds: z.array(z.string()),
  progress,
  enrichment: z.object({
    fields: z.record(z.string(), z.unknown()),
    components: z.array(
      z.object({
        component: z.string(),
        status: z.enum(['pending', 'processing', 'available', 'unavailable', 'failed']),
        reasonCode: nullableString,
      })
    ),
  }),
  occurrences: z.array(
    z.object({
      id: z.string(),
      route: z.string(),
      contributor: z.string(),
      subscriptionId: nullableString,
      createdAt: z.string(),
    })
  ),
  /** Why it arrived on its own: someone you follow everywhere (docs/people.md, "Follow a person"). */
  reason: z
    .object({
      kind: z.literal('person'),
      personName: z.string(),
      /** Where the finder found it, and on which channel or show, when known. */
      foundVia: z.enum(['youtube', 'itunes', 'podcastindex', 'pool']).optional(),
      show: z.string().optional(),
    })
    .optional(),
});
const receipt = z.object({
  item: z.object({
    id: z.string(),
    contentId: z.string(),
    status: z.literal('saved'),
    archived: z.literal(false),
    url: z.string(),
  }),
  save: z.object({ id: z.string(), outcome: z.enum(['created', 'already_saved', 'reactivated']) }),
  enrichment: z.object({ status: z.enum(['pending', 'processing', 'available']) }),
});
const match = z
  .object({
    field: z.string(),
    excerpt: z.string(),
    contributionId: nullableString.optional(),
    matchedBy: z.array(z.string()).optional(),
    startSeconds: z.number().optional(),
    endSeconds: z.number().optional(),
  })
  .passthrough();
const annotation = annotationSchema.safeExtend({
  id: z.string(),
  contributor: z.string().optional(),
  createdAt: z.string().optional(),
  updatedAt: z.string().optional(),
});
const collection = collectionSchema.extend({
  id: z.string(),
  createdAt: z.string().optional(),
  updatedAt: z.string().optional(),
  notes: z
    .array(
      z.object({
        id: z.string(),
        text: z.string(),
        itemIds: z.array(z.string()),
        contributor: z.string().optional(),
        createdAt: z.string().optional(),
        updatedAt: z.string().optional(),
      })
    )
    .optional(),
});
const source = z.object({
  id: z.string(),
  url: z.string(),
  name: nullableString,
  platform: z.string().optional(),
  createdAt: z.string().optional(),
  routes: z
    .array(
      z.object({ id: z.string(), url: z.string(), kind: z.string(), name: z.string().optional() })
    )
    .optional(),
});
const subscription = z.object({
  id: z.string(),
  sourceId: z.string(),
  routeId: z.string(),
  autoSave: z.boolean(),
  filters: subscriptionFiltersSchema,
  status: z.enum(['active', 'unsubscribed']),
  initialized: z.boolean(),
  nextPollAt: z.string(),
  lastSuccessAt: nullableString,
  lastErrorCode: nullableString,
  createdAt: z.string(),
  updatedAt: z.string(),
});
const job = z.object({
  id: z.string(),
  kind: z.enum(['enrich', 'sync', 'index']),
  status: z.enum(['pending', 'running', 'succeeded', 'failed', 'cancelled']),
  attempts: z.number().int(),
  errorCode: nullableString,
  createdAt: z.string(),
  updatedAt: z.string(),
  itemId: nullableString.optional(),
  availableAt: z.string().optional(),
});
const pending = z.object({ jobId: z.string(), status: z.string() });
const material = z.object({ field: z.string(), value: z.unknown(), provenance: z.unknown() });

const appVersionSchema = z.object({
  version: z.string().nullable(),
  build: z.string().nullable(),
  os: z.string().nullable(),
  device: z.string().nullable(),
});
const timelineEventSchema = z.object({
  at: z.string(),
  type: z.string(),
  surface: z.string().nullable(),
  itemId: z.string().nullable(),
  item: z
    .object({
      type: z.string().nullable(),
      creator: z.string().nullable(),
      title: z.string().nullable(),
    })
    .nullable(),
  props: z.record(z.string(), z.union([z.string(), z.number(), z.boolean(), z.null()])),
});
const adminItemSchema = z.object({
  id: z.string(),
  state: z.enum(['inbox', 'starter', 'saved', 'archived', 'dismissed', 'deleted']),
  type: z.string().nullable(),
  platform: z.string().nullable(),
  creator: z.string().nullable(),
  via: z.object({
    route: z.string().nullable(),
    contributor: z.string().nullable(),
    source: z.string().nullable(),
  }),
  arrivedAt: z.string(),
  savedAt: z.string().nullable(),
  decidedAt: z.string().nullable(),
  openedAt: z.string().nullable(),
  progress: z
    .object({
      position: z.number().nullable(),
      unit: z.string().nullable(),
      completedAt: z.string().nullable(),
    })
    .nullable(),
  title: z.string().nullable(),
});
const homeCardShape = item
  .pick({ id: true, status: true, archived: true, savedAt: true, progress: true })
  .extend({
    content: item.shape.content.omit({ id: true }).extend({
      publishedAt: z.string().optional(),
      preview: z.string().optional(),
      readMinutes: z.number().int().positive().optional(),
      threadPosts: z.number().int().min(2).optional(),
    }),
    // As on the item, but holding only `thread`, when the item keeps a conversation.
    enrichment: item.shape.enrichment.pick({ fields: true }),
  });
const schemaSources: Record<string, z.ZodType> = {
  SaveInput: saveSchema,
  SaveReceipt: receipt,
  SavePreviewInput: savePreviewSchema,
  SavePreview: z.object({
    preview: z.object({
      url: z.string(),
      platform: z.string(),
      type: z.string(),
      title: nullableString,
      creator: nullableString,
      creatorImageUrl: nullableString,
      thumbnailUrl: nullableString,
      siteName: nullableString,
      description: nullableString,
      durationSeconds: z.number().nullable(),
      readingTimeMinutes: z.number().int().positive().nullable(),
    }),
    existing: z
      .object({
        itemId: z.string(),
        status: z.enum(['saved', 'received', 'dismissed']),
        archived: z.boolean(),
      })
      .nullable(),
  }),
  CreatorList: z.object({
    creators: z.array(
      z.object({
        name: z.string(),
        platform: nullableString,
        kind: z.enum(['channel', 'show', 'publication', 'account']).nullable(),
        url: nullableString,
        imageUrl: nullableString,
        types: z.record(z.string(), z.number().int()),
        counts: z.object({
          total: z.number().int(),
          saved: z.number().int(),
          inProgress: z.number().int(),
          finished: z.number().int(),
          inbox: z.number().int(),
          archived: z.number().int(),
        }),
        latestAt: nullableString,
        followable: z.boolean(),
        followUrl: nullableString,
        subscription: z
          .object({ id: z.string(), sourceId: z.string(), createdAt: z.string() })
          .nullable(),
      })
    ),
    nextCursor: nullableString,
  }),
  Library: z.object({
    counts: z.object({
      saved: z.number().int(),
      inProgress: z.number().int(),
      finished: z.number().int(),
      archived: z.number().int(),
      inbox: z.number().int(),
      creators: z.number().int(),
      tags: z.number().int(),
      collections: z.number().int(),
    }),
    byType: z.record(z.string(), z.number().int()),
  }),
  TagList: z.object({
    tags: z.array(z.object({ name: z.string(), count: z.number().int().positive() })),
  }),
  Item: item,
  ItemPatch: patchItemSchema,
  ItemPatchResult: z.object({ id: z.string(), status: z.string(), archived: z.boolean() }),
  ItemList: z.object({
    items: z.array(item),
    nextCursor: nullableString,
    total: z.number().int().nonnegative().optional(),
  }),
  OpenedItemList: z.object({ items: z.array(item.extend({ openedAt: z.string() })) }),
  OpenRecorded: z.object({ itemId: z.string(), openedAt: z.string() }),
  OpenContext: openContextSchema,
  ActivityBatch: activityBatchSchema,
  DeviceInput: deviceSchema,
  Stats: z.object({
    period: z.object({ from: z.string(), to: z.string(), days: z.number().int() }),
    activity: z.object({
      daysActive: z.number().int(),
      sessions: z.number().int(),
      shown: z.number().int(),
      opened: z.number().int(),
      openedItems: z.number().int(),
      finished: z.number().int(),
      saved: z.number().int(),
      searches: z.number().int(),
    }),
    backlog: z.object({
      open: z.number().int(),
      saved: z.number().int(),
      finished: z.number().int(),
      archived: z.number().int(),
      change: z.number().int(),
    }),
    inbox: z.object({
      arrived: z.number().int(),
      saved: z.number().int(),
      dismissed: z.number().int(),
      waiting: z.number().int(),
      medianHoursToTriage: z.number().nullable(),
    }),
    home: z.object({
      editionsPublished: z.number().int(),
      opensBySection: z.array(
        z.object({
          surface: z.string().nullable(),
          section: z.string().nullable(),
          opened: z.number().int(),
        })
      ),
    }),
    byType: z.array(
      z.object({ type: z.string(), opened: z.number().int(), finished: z.number().int() })
    ),
    creators: z.array(
      z.object({
        name: z.string(),
        opened: z.number().int(),
        finished: z.number().int(),
        dismissed: z.number().int(),
        shown: z.number().int(),
      })
    ),
    daily: z.array(
      z.object({
        date: z.string(),
        opened: z.number().int(),
        finished: z.number().int(),
        saved: z.number().int(),
      })
    ),
  }),
  OwnerStatus: z.object({
    observedAt: z.string(),
    healthy: z.boolean(),
    alerts: z.array(
      z.object({
        code: z.string(),
        status: z.enum(['open', 'resolved']),
        firstSeenAt: z.string(),
        lastSeenAt: z.string(),
        resolvedAt: z.string().nullable(),
        occurrences: z.number().int(),
      })
    ),
    cron: z.object({
      lastStartedAt: z.string().nullable(),
      lastSucceededAt: z.string().nullable(),
      lastFailedAt: z.string().nullable(),
      errorCategory: z.string().nullable(),
      ageSeconds: z.number().int().nullable(),
    }),
    jobs: z.object({
      failed: z.number().int(),
      ready: z.number().int(),
      oldestReadyAgeSeconds: z.number().int(),
    }),
    subscriptions: z.object({
      active: z.number().int(),
      stale: z.number().int(),
      errors: z.number().int(),
      oldestSuccessAt: z.string().nullable(),
    }),
    homeEdition: z.object({ generatedAt: z.string().nullable() }),
    push: z.object({ devices: z.number().int(), configured: z.boolean() }),
    releaseSha: z.string(),
  }),
  Device: z.object({
    id: z.string(),
    environment: z.enum(['sandbox', 'production']),
    createdAt: z.string(),
    updatedAt: z.string(),
  }),
  PushResult: z.object({
    sent: z.number().int(),
    failed: z.number().int(),
    removed: z.number().int(),
    configured: z.boolean(),
  }),
  ActivityReceipt: z.object({ accepted: z.number().int(), ignored: z.number().int() }),
  SearchInput: searchSchema,
  HomeDraft: homeDraftInputSchema,
  HomeCandidates: z.object({
    at: z.string(),
    window: z.object({
      days: z.number().int(),
      since: z.string(),
      limit: z.number().int(),
      truncated: z.boolean(),
    }),
    eligible: z.number().int().min(0),
    edition: z
      .object({
        id: z.string(),
        generatedAt: z.string(),
        leadBeforeRecent: z.boolean(),
        collections: z.array(
          z.object({
            title: z.string(),
            itemIds: z.array(z.string()),
            dropped: z.number().int().min(0),
          })
        ),
      })
      .nullable(),
    items: z.array(
      z.object({
        id: z.string(),
        title: z.string().nullable(),
        type: z.string(),
        platform: z.string(),
        creator: z.string().nullable(),
        savedAt: z.string().nullable(),
        publishedAt: z.string().nullable(),
        hasImage: z.boolean(),
        started: z.boolean(),
        durationSeconds: z.number().optional(),
        tags: z.array(z.string()),
        about: z.string().optional(),
        live: z.enum(['recentlyOpened', 'justSaved']).optional(),
        edition: z.object({ collection: z.number().int(), shown: z.boolean() }).optional(),
      })
    ),
  }),
  HomePublishInput: homePublishSchema,
  ZineCreate: zineCreateSchema,
  ZineUpdate: zineUpdateSchema,
  ZinePublishInput: zinePublishSchema,
  ZineSummary: zineSummary,
  ZineList: z.object({ zines: z.array(zineSummary) }),
  Zine: zineSummary.extend({
    sections: z.array(
      zineSectionSchema.extend({
        items: z.array(z.object({ itemId: z.string(), note: nullableString })),
      })
    ),
    // Each item that still exists, as a Home card (see Home).
    cards: z.record(z.string(), z.looseObject({ id: z.string() })),
  }),
  SharedZine: z.union([
    z.object({
      kind: z.enum(['public', 'invite']),
      slug: z.string(),
      url: z.string(),
      title: z.string(),
      intro: nullableString,
      author: z.object({ name: nullableString }),
      publishedAt: z.string(),
      sections: z.array(
        z.object({
          id: z.string(),
          title: z.string(),
          layout: z.enum(['lead', 'rail', 'grid']),
          // Home cards without personal state, each with the author's note.
          cards: z.array(z.looseObject({ id: z.string(), note: nullableString })),
        })
      ),
    }),
    // A personal link before it is opened signed in.
    z.object({
      kind: z.literal('invite'),
      title: z.string(),
      author: z.object({ name: nullableString }),
      spent: z.boolean(),
    }),
  ]),
  ZineInvite: z.object({ code: z.string(), url: z.string(), createdAt: z.string() }),
  ItemShareInput: itemShareSchema,
  ItemShare: z.object({ code: z.string(), url: z.string(), createdAt: z.string() }),
  SharedItem: z.object({
    kind: z.literal('item'),
    code: z.string(),
    url: z.string(),
    author: z.object({ name: nullableString }),
    sharedAt: z.string(),
    // A Home card without personal state.
    card: z.looseObject({ id: z.string(), content: z.looseObject({ url: z.string() }) }),
  }),
  ZineLinkOpen: inviteClaimSchema,
  FollowRequest: z.object({ urls: z.array(z.string()).min(1).max(150) }),
  OpmlRequest: z.object({ opml: z.string(), offset: z.number().int().optional() }),
  FollowResult: z.object({
    followed: z.number().int(),
    already: z.number().int(),
    failed: z.number().int(),
    results: z.array(
      z.object({
        url: z.string(),
        status: z.enum(['followed', 'already', 'failed']),
        sourceId: z.string().optional(),
        subscriptionId: z.string().optional(),
        name: z.string().optional(),
        code: z.string().optional(),
      })
    ),
  }),
  OpmlResult: z
    .object({
      followed: z.number().int(),
      already: z.number().int(),
      failed: z.number().int(),
      results: z.array(
        z.object({
          url: z.string(),
          status: z.enum(['followed', 'already', 'failed']),
          sourceId: z.string().optional(),
          subscriptionId: z.string().optional(),
          name: z.string().optional(),
          code: z.string().optional(),
        })
      ),
    })
    .extend({
      total: z.number().int(),
      offset: z.number().int(),
      next: z.number().int().nullable(),
    }),
  ZineFollowResult: z
    .object({
      followed: z.number().int(),
      already: z.number().int(),
      failed: z.number().int(),
      results: z.array(
        z.object({
          url: z.string(),
          status: z.enum(['followed', 'already', 'failed']),
          sourceId: z.string().optional(),
          subscriptionId: z.string().optional(),
          name: z.string().optional(),
          code: z.string().optional(),
        })
      ),
    })
    .extend({ creators: z.number().int() }),
  YouTubeSubscriptions: z.object({
    channels: z.array(
      z.object({
        channelId: z.string(),
        title: z.string(),
        url: z.string(),
        imageUrl: nullableString,
        following: z.boolean(),
      })
    ),
  }),
  FollowingSite: z.object({
    subscription: z
      .object({ id: z.string(), sourceId: z.string(), createdAt: z.string() })
      .nullable(),
  }),
  Following: z.object({
    sources: z.array(
      z.object({
        subscriptionId: z.string(),
        sourceId: z.string(),
        name: nullableString,
        url: z.string(),
        platform: z.string(),
        createdAt: z.string(),
        lastSuccessAt: nullableString,
        lastErrorCode: nullableString,
        waiting: z.number().int(),
        podcast: z.boolean(),
      })
    ),
  }),
  ZinesReceived: z.object({
    zines: z.array(
      z.object({
        code: z.string(),
        title: z.string(),
        intro: nullableString,
        author: z.object({ name: nullableString }),
        publishedAt: z.string(),
        receivedAt: z.string(),
        openedAt: z.string(),
        items: z.number().int(),
        coverItemId: nullableString,
        coverItemIds: z.array(z.string()),
      })
    ),
  }),
  Circle: z.object({
    members: z.array(
      z.object({
        memberId: z.string(),
        name: nullableString,
        zineId: nullableString,
        joinedAt: z.string(),
      })
    ),
  }),
  PersonSummary: z.object({
    id: z.string(),
    name: z.string(),
    imageUrl: nullableString,
    makes: z.array(
      z.object({
        creator: z.string(),
        role: z.enum(['maker', 'host']),
        platform: nullableString,
        kind: z.enum(['channel', 'show', 'publication', 'account']).nullable(),
        following: z.boolean(),
      })
    ),
    links: z.array(
      z.object({
        platform: z.enum(['x', 'instagram', 'threads', 'linkedin', 'tiktok']),
        handle: z.string(),
        url: z.string(),
        source: z.enum(['notes', 'account', 'web', 'owner']),
      })
    ),
    following: z.boolean(),
    total: z.number().int(),
    newCount: z.number().int(),
    latestAt: nullableString,
  }),
  // The overview, or with `section` or `creator` one page of people.
  People: z.union([
    z.object({
      circle: z.object({
        members: z.array(
          z.object({
            memberId: z.string(),
            name: nullableString,
            joinedAt: z.string(),
            received: z.number().int(),
            opened: z.number().int(),
            lastAt: z.string(),
          })
        ),
        activity: z.array(
          z.object({
            kind: z.enum(['received', 'opened']),
            memberId: z.string(),
            name: nullableString,
            zineTitle: z.string(),
            // A zine they sent you: the personal link to open it again.
            code: nullableString,
            at: z.string(),
          })
        ),
      }),
      following: z.object({
        total: z.number().int(),
        people: z.array(z.looseObject({ id: z.string() })),
      }),
      network: z.object({
        total: z.number().int(),
        people: z.array(z.looseObject({ id: z.string() })),
      }),
      // How far Claude has got with your shows and people (docs/people.md, "Progress").
      status: z.object({
        sources: z.object({
          total: z.number().int(),
          resolved: z.number().int(),
          failing: z.number().int(),
        }),
        people: z.object({
          total: z.number().int(),
          lookedUp: z.number().int(),
          withSocials: z.number().int(),
          withPhoto: z.number().int(),
          failing: z.number().int(),
        }),
        today: z.object({ lookups: z.number().int(), cap: z.number().int() }),
        lastActivityAt: nullableString,
        pictures: z.object({
          total: z.number().int(),
          checked: z.number().int(),
          found: z.number().int(),
          failing: z.number().int(),
          lastError: nullableString,
        }),
      }),
    }),
    z.object({
      people: z.array(z.looseObject({ id: z.string(), name: z.string() })),
      nextCursor: nullableString,
    }),
  ]),
  // Where people turned up lately (docs/people.md, "Lately").
  PeopleLately: z.object({
    entries: z.array(
      z.looseObject({
        id: z.string(),
        kind: z.enum(['appeared', 'made', 'mentioned', 'posted']),
        at: z.string(),
        person: z.object({
          id: z.string(),
          name: z.string(),
          imageUrl: nullableString,
          following: z.boolean(),
        }),
        title: nullableString,
        creator: nullableString,
        url: z.string(),
        imageUrl: nullableString,
        itemId: nullableString,
        status: z.enum(['saved', 'inbox']).nullable(),
        more: z.number().int(),
        quote: nullableString,
        /** Found by the appearance finder for someone you follow everywhere. */
        found: z.boolean().optional(),
        people: z.array(
          z.object({
            id: z.string(),
            name: z.string(),
            imageUrl: nullableString,
            following: z.boolean(),
            kind: z.enum(['appeared', 'made', 'mentioned', 'posted']),
          })
        ),
      })
    ),
    nextCursor: nullableString,
    // People making the rounds (docs/people.md, "Making the rounds"); first page only.
    rounds: z
      .array(
        z.object({
          personId: z.string(),
          name: z.string(),
          imageUrl: nullableString,
          showCount: z.number().int(),
          days: z.number().int(),
          reason: nullableString,
          picks: z.array(
            z.looseObject({ id: z.string(), title: nullableString, why: nullableString })
          ),
          rest: z.array(z.looseObject({ id: z.string(), title: nullableString })),
          sameGround: nullableString,
        })
      )
      .optional(),
  }),
  // In their own words (docs/people.md): their posts and writing on Bluesky, Mastodon and blogs.
  PersonPosts: z.object({
    posts: z.array(
      z.object({
        id: z.string(),
        platform: z.enum(['bluesky', 'mastodon', 'blog']),
        handle: z.string(),
        url: z.string(),
        text: z.string(),
        createdAt: z.string(),
        kind: z.enum(['post', 'writing']),
        link: z
          .object({
            url: z.string(),
            title: nullableString,
            image: nullableString,
            domain: z.string(),
          })
          .optional(),
      })
    ),
    sources: z.array(
      z.object({
        platform: z.enum(['bluesky', 'mastodon', 'blog']),
        handle: z.string(),
        url: z.string(),
      })
    ),
    unsupported: z.array(z.enum(['x', 'threads', 'instagram', 'linkedin', 'tiktok'])),
    nextCursor: nullableString,
  }),
  PeopleLatelyPicks: z.object({
    picks: z.array(
      z.object({
        kind: z.enum(['appeared', 'made', 'talked']),
        shows: z.array(z.string()),
        rounds: z.object({ showCount: z.number().int() }).nullable().optional(),
        entry: z.looseObject({ id: z.string(), kind: z.string() }),
      })
    ),
  }),
  // Who they talk to (docs/people.md, "Who they talk to").
  PersonConnections: z.object({
    conversations: z.number().int(),
    people: z.array(
      z.object({
        personId: nullableString,
        name: z.string(),
        imageUrl: nullableString,
        count: z.number().int(),
        kinds: z.array(z.enum(['cohost', 'hosted', 'together'])),
        shows: z.array(z.string()),
        following: z.boolean(),
        since: z.string(),
      })
    ),
    hosts: z.array(
      z.object({
        personId: nullableString,
        name: z.string(),
        imageUrl: nullableString,
        count: z.number().int(),
        kinds: z.array(z.enum(['cohost', 'hosted', 'together'])),
        shows: z.array(z.string()),
        following: z.boolean(),
        since: z.string(),
      })
    ),
    suggestions: z.array(
      z.object({
        personId: nullableString,
        name: z.string(),
        imageUrl: nullableString,
        reason: z.string(),
        ties: z.array(z.string()),
      })
    ),
  }),
  PeopleSuggestions: z.object({
    suggestions: z.array(
      z.object({
        personId: nullableString,
        name: z.string(),
        imageUrl: nullableString,
        reason: z.string(),
        ties: z.array(z.string()),
      })
    ),
  }),
  PersonDetail: z.object({
    person: z
      .looseObject({
        id: z.string(),
        name: z.string(),
        makes: z.array(
          z.looseObject({
            creator: z.string(),
            role: z.enum(['maker', 'host']),
            url: nullableString,
            imageUrl: nullableString,
            total: z.number().int(),
            newCount: z.number().int(),
            with: z.array(z.object({ id: z.string(), name: z.string() })),
          })
        ),
      })
      .nullable(),
    suggestions: z.array(z.looseObject({ id: z.string(), name: z.string() })),
  }),
  PersonUpdate: z
    .object({
      name: z.string().min(1).max(200).nullable().optional(),
      hidden: z.boolean().optional(),
    })
    .strict(),
  PersonOther: z.object({ personId: z.string() }).strict(),
  PersonCreatorChange: z
    .object({ creator: z.string(), action: z.enum(['add', 'remove']) })
    .strict(),
  PersonLinkChange: z.object({ url: z.string(), action: z.enum(['add', 'remove']) }).strict(),
  // Follow a person everywhere (docs/people.md, "Follow a person"); options default as shown.
  PersonFollow: z
    .object({
      options: z
        .object({
          guests: z.boolean().default(true),
          talks: z.boolean().default(true),
          writing: z.boolean().default(true),
          clips: z.boolean().default(false),
          push: z.boolean().default(true),
        })
        .partial()
        .strict()
        .optional(),
    })
    .strict(),
  // "Not an appearance" on an item a follow brought (docs/people.md, "Follow a person").
  PersonNotThem: z.object({ itemId: z.string() }).strict(),
  PersonNotThemResult: z.object({
    itemId: z.string(),
    dismissed: z.boolean(),
    blockedShow: nullableString,
  }),
  HomePublished: z.object({ editionId: z.string(), generatedAt: z.string() }),
  /** `card` is null when nothing unfinished matches; `total` counts what it was picked from. */
  HomePick: z.object({ card: homeCardShape.nullable(), total: z.number().int().min(0) }),
  /**
   * `card` is the one to swipe now, `onLike` and `onPass` the one each answer brings. Once few are
   * `left` those are null and `finalists` holds them, best match first, beside the latest `liked`.
   */
  HomeMood: z.object({
    total: z.number().int().min(0),
    left: z.number().int().min(0),
    leaning: z.array(z.string()),
    card: homeCardShape.nullable(),
    onLike: homeCardShape.nullable(),
    onPass: homeCardShape.nullable(),
    finalists: z.array(homeCardShape),
    liked: z.array(homeCardShape),
  }),
  Home: z.object({
    editionId: nullableString,
    generatedAt: nullableString,
    counts: z.object({
      saved: z.number().int(),
      inbox: z.number().int(),
      savedByType: z.record(z.string(), z.number().int()),
    }),
    sections: z.array(
      z.object({
        id: z.string(),
        kind: z.enum(['resume', 'recent', 'collection', 'missed']),
        title: z.string(),
        cards: z.array(homeCardShape),
        /** Collections only: further eligible ids waiting behind the shown cards. */
        backlog: z.number().int().min(0).optional(),
        /**
         * Collections only, when not the default spotlight: `grid` draws the cards as a tight
         * two-column, three-row grid in swipeable pages of six.
         */
        layout: z.enum(['spotlight', 'grid']).optional(),
      })
    ),
  }),
  SearchResult: z.object({
    items: z.array(item.extend({ matches: z.array(match), score: z.number().optional() })),
    nextCursor: nullableString,
    resultWindow: z.number().optional(),
    index: z.object({ pendingItems: z.number(), eventuallyConsistent: z.boolean() }).optional(),
  }),
  ContextInput: contextSchema,
  ContextPatch: contextSchema.pick({ text: true }),
  Context: context,
  ContextPatchResult: context.pick({ id: true, text: true, updatedAt: true }),
  ContextList: z.object({ entries: z.array(context) }),
  ProgressInput: progressSchema,
  BookSaveInput: bookSaveSchema,
  BookSaved: z.object({
    itemId: z.string(),
    created: z.boolean(),
    state: z.enum(readingStates),
  }),
  BookSearch: z.object({ books: z.array(book) }),
  OwnBooks: z.object({
    books: z.array(
      z.object({
        itemId: z.string(),
        title: z.string(),
        author: nullableString,
        state: z.enum(readingStates).nullable(),
      })
    ),
  }),
  ItemBooks: z.object({
    status: z.enum(['ready', 'unavailable']),
    books: z.array(book),
    from: z.array(
      z.object({
        itemId: z.string(),
        title: nullableString,
        creator: nullableString,
        type: z.string(),
        platform: nullableString,
      })
    ),
    audiobook: nullableString
      .optional()
      .describe("For a book, its audiobook's page on Spotify, when Spotify has one in the US"),
  }),
  Progress: progress,
  AnnotationInput: annotationSchema,
  Annotation: annotation,
  AnnotationList: z.object({
    annotations: z.array(
      z.object({
        id: z.string(),
        kind: z.enum(['note', 'highlight', 'timestamp']),
        text: nullableString,
        anchor: z.unknown(),
        contributor: z.string(),
        createdAt: z.string(),
        updatedAt: z.string(),
      })
    ),
  }),
  CollectionInput: collectionSchema,
  CollectionPatch: collectionSchema.partial(),
  Collection: collection,
  CollectionList: z.object({ collections: z.array(collection), nextCursor: nullableString }),
  CollectionMembershipInput: z
    .object({ position: z.number().finite().min(-1e9).max(1e9).optional() })
    .strict(),
  Membership: z.object({ collectionId: z.string(), itemId: z.string() }),
  OrderedItems: z.object({
    items: z.array(z.object({ position: z.number(), item })),
    nextCursor: nullableString,
  }),
  CollectionNoteInput: collectionNoteSchema,
  CollectionNote: collectionNoteSchema.extend({ id: z.string(), createdAt: z.string().optional() }),
  ContributionInput: contributionSchema,
  ContributionReceipt: z.object({
    id: z.string(),
    field: z.string(),
    category: z.string(),
    provenance: z.unknown(),
    contributor: z.string(),
    visibility: z.literal('private'),
    updatedAt: z.string(),
  }),
  Contribution: material.extend({ id: z.string(), category: z.string(), contributor: z.string() }),
  ContributionList: z.object({
    contributions: z.array(
      z.object({
        id: z.string(),
        field: z.string(),
        category: z.string(),
        contributor: z.string(),
        visibility: z.enum(['private', 'public']),
        provenance: z.unknown(),
        value: z.unknown().optional(),
        artifactAvailable: z.boolean(),
        createdAt: z.string(),
        updatedAt: z.string(),
      })
    ),
  }),
  Material: material,
  ReaderDocument: z.object({
    itemId: z.string(),
    url: z.string(),
    title: z.string().optional(),
    creator: z.string().optional(),
    creatorImageUrl: z.url().optional(),
    publishedAt: z.string().optional(),
    readMinutes: z.number().int().positive().optional(),
    status: z.enum(['available', 'unavailable']),
    reasonCode: z.string().optional(),
    source: z.enum(['saved', 'fetched']).optional(),
    coverage: z.enum(['complete', 'partial', 'unknown']).optional(),
    blocks: readerBlocksSchema,
  }),
  ReconciliationInput: reconciliationSchema,
  ReconciliationResult: z.object({
    outcome: z.enum(['merged', 'unchanged', 'suppressed']),
    sourceItemId: z.string(),
    canonicalItemId: z.string(),
    eventId: nullableString,
  }),
  IdentityAliases: z.object({
    canonicalItemId: z.string(),
    contentId: z.string(),
    aliases: z.array(
      z.object({
        itemId: z.string(),
        contentId: z.string(),
        url: z.string(),
        createdAt: z.string(),
      })
    ),
    nextCursor: nullableString,
  }),
  ReconciliationEvents: z.object({
    events: z.array(
      z.object({
        id: z.string(),
        sourceItemId: z.string(),
        targetItemId: z.string(),
        contributor: z.string(),
        evidence: z.object({
          method: z.enum(['http-redirect', 'platform-identifier']),
          sourceUrl: z.string(),
          finalUrl: z.string(),
          observedAt: z.string(),
        }),
        state: z.object({
          originalSourceItemId: z.string(),
          originalTargetItemId: z.string(),
          source: z.unknown(),
          target: z.unknown(),
          lifecycleResolution: z.enum(['source_explicit_or_new', 'existing_target']),
          progress: z.unknown(),
          collectionPositionConflicts: z.array(z.unknown()),
          collapsedRelationships: z.array(z.unknown()),
        }),
        createdAt: z.string(),
      })
    ),
    nextCursor: nullableString,
  }),
  RelationshipInput: relationshipSchema,
  RelationshipUpdate: relationshipUpdateSchema,
  RelationshipCreated: z.object({
    id: z.string(),
    sourceItemId: z.string(),
    targetContentId: z.string(),
    kind: z.string(),
    created: z.boolean(),
  }),
  RelationshipUpdated: z.object({
    id: z.string(),
    provenance: contributionSchema.shape.provenance,
  }),
  RelationshipList: z.object({
    relationships: z.array(
      z.object({
        id: z.string(),
        kind: z.string(),
        direction: z.enum(['outgoing', 'incoming']),
        source: z.object({ itemId: z.string(), url: z.string() }),
        target: z.object({
          itemId: nullableString,
          contentId: z.string(),
          url: z.string(),
          platform: z.string(),
          type: z.string(),
        }),
        contributor: z.string(),
        provenance: contributionSchema.shape.provenance,
        createdAt: z.string(),
        updatedAt: z.string(),
      })
    ),
    nextCursor: nullableString,
  }),
  SourceResolveInput: z.object({ url: z.string().url().max(8192) }).strict(),
  Source: source,
  SourceList: z.object({ sources: z.array(source), nextCursor: nullableString }),
  SubscriptionInput: subscribeSchema,
  Subscription: subscription,
  SubscriptionCreated: subscribeSchema.extend({
    id: z.string(),
    status: z.literal('active'),
    jobId: z.string(),
  }),
  SubscriptionList: z.object({ subscriptions: z.array(subscription), nextCursor: nullableString }),
  SubscriptionPatch: z
    .object({
      autoSave: z.boolean().optional(),
      filters: subscriptionFiltersSchema.optional(),
      status: z.enum(['active', 'unsubscribed']).optional(),
    })
    .strict(),
  Job: job,
  JobList: z.object({ jobs: z.array(job) }),
  Pending: pending,
  TokenInput: tokenInputSchema,
  TokenCreated: z.object({
    id: z.string(),
    name: z.string(),
    token: z.string(),
    scopes: z.array(z.enum(tokenScopes)),
    expiresAt: z.string(),
    createdAt: z.string(),
  }),
  TokenList: z.object({
    tokens: z.array(
      z.object({
        id: z.string(),
        name: z.string(),
        expiresAt: z.string(),
        revokedAt: nullableString,
        createdAt: z.string(),
        lastUsedAt: nullableString,
        scopes: z.array(z.enum(tokenScopes)),
      })
    ),
  }),
  MemberPage: z.object({
    items: z.array(z.unknown()),
    total: z.number().nullable(),
    nextCursor: nullableString,
    consistency: z.enum(['live', 'retained']),
    complete: z.boolean(),
  }),
  ExportManifest: z.object({
    schemaVersion: z.literal(1),
    consistency: z.literal('live'),
    sections: z.array(z.string()),
    credentialsIncluded: z.literal(false),
    description: z.string(),
  }),
  ExportPage: z.object({
    schemaVersion: z.literal(1),
    consistency: z.literal('live'),
    section: z.string(),
    records: z.array(z.record(z.string(), z.unknown())),
    nextCursor: nullableString,
  }),
  DataErased: z.object({
    authoritativeDataDeleted: z.literal(true),
    derivedArtifactCleanup: z.literal('queued'),
    erasedAt: z.string(),
  }),
  GoogleCredentialInput: googleCredentialSchema,
  ConnectionResult: z.object({ provider: z.literal('google'), status: z.literal('active') }),
  AuthorizationCodeInput: authorizationCodeSchema,
  ConnectionGrantResult: z.object({
    provider: z.enum(['google', 'spotify', 'x']),
    status: z.literal('active'),
    scopes: z.array(z.string()),
  }),
  ImportSettingsInput: importSettingsSchema,
  ImportResult: z.object({ import: importSchema, playlistCreated: z.boolean().optional() }),
  ImportList: z.object({ imports: z.array(importSchema) }),
  ImportSyncQueued: z.object({ queued: z.boolean() }),
  ConnectionList: z.object({
    connections: z.array(
      z.object({
        provider: z.enum(['google', 'spotify', 'x']),
        scopes: z.string().nullable(),
        status: z.enum(['active', 'reauthorization_required']),
        createdAt: z.string(),
        updatedAt: z.string(),
      })
    ),
  }),
  EventPage: z.object({
    events: z.array(eventSchema),
    nextCursor: z.string(),
    hasMore: z.boolean(),
    retentionDays: z.number(),
  }),
  WebhookInput: webhookInputSchema,
  WebhookPatch: webhookPatchSchema,
  Webhook: webhookSchema,
  WebhookCreated: webhookSchema.extend({
    secret: z
      .string()
      .meta({ format: 'password', description: 'Signing secret shown only on creation' }),
  }),
  WebhookList: z.object({ webhooks: z.array(webhookSchema) }),
  WebhookDeliveries: z.object({
    deliveries: z.array(
      z.object({
        id: z.string(),
        eventSequence: z.number(),
        status: z.string(),
        attempts: z.number(),
        availableAt: z.string(),
        httpStatus: z.number().nullable(),
        errorCode: z.string().nullable(),
        createdAt: z.string(),
        updatedAt: z.string(),
      })
    ),
    nextCursor: z.string().nullable(),
  }),
  WebhookDispatch: z.object({ accepted: z.literal(true), candidates: z.number().int() }),
  DeliveryRetry: z.object({ queued: z.literal(true) }),
  IndexRebuild: z.object({ queued: z.literal(true), items: z.number().int() }),
  OperationalStatus: z.object({
    indexing: z.object({ total: z.number().int(), dirty: z.number().int() }),
    observedAt: z.string(),
    deploymentId: z.string(),
    environment: z.string(),
    jobs: z.record(z.string(), z.unknown()),
    subscriptions: z.record(z.string(), z.unknown()),
    cron: z.record(z.string(), z.unknown()),
    conditions: z.record(z.string(), z.boolean()),
    usage: z.record(z.string(), z.unknown()),
    scope: z.string(),
  }),
  Usage: z.object({
    policy: z.record(z.string(), z.number()),
    windows: z.array(
      z.object({
        metric: z.string(),
        subject: z.string(),
        windowStart: z.string(),
        resetAt: z.string(),
        used: z.number(),
        limit: z.number(),
      })
    ),
    accounting: z.string(),
    retention: z.string(),
  }),
  OperationalAlerts: z.object({ alerts: z.array(alertSchema) }),
  LegacySyncStatus: z.object({ configured: z.boolean() }).loose(),
  PeopleFinder: z.object({
    names: z.object({
      total: z.number().int(),
      checked: z.number().int(),
      failing: z.number().int(),
    }),
    appearances: z.number().int(),
    /** Claude's check of each candidate: only `appearance` is delivered. */
    verdicts: z.object({
      appearance: z.number().int(),
      about: z.number().int(),
      other: z.number().int(),
      unchecked: z.number().int(),
    }),
    youtubeSearchesToday: z.number().int(),
    youtubeSearchCap: z.number().int(),
  }),
  PeoplePictures: z.object({
    handles: z.number().int(),
    never: z.number().int().nullable(),
    found: z.number().int().nullable(),
    failing: z.number().int().nullable(),
    none: z.number().int().nullable(),
    checked24h: z.number().int().nullable(),
    lastCheckedAt: z.string().nullable(),
    source: z.enum(['x_api', 'unavatar']),
    dailyCap: z.number().int(),
    errors: z.array(z.object({ error: z.string(), n: z.number().int() })),
  }),
  LegacySyncInput: z.object({
    dryRun: z.boolean().default(true),
    after: z.object({ updatedAt: z.string(), id: z.string() }).optional(),
  }),
  LegacySyncResult: z.object({ enabled: z.boolean() }).loose(),
  OperationalCheck: z.object({
    status: z.record(z.string(), z.unknown()),
    alerts: z.array(alertSchema),
  }),
  Health: z.object({
    service: z.literal('zine-api'),
    releaseSha: z.string(),
    status: z.literal('ok'),
    version: z.string(),
    deploymentId: z.string(),
  }),
  Me: z.object({
    id: z.string(),
    contributor: z.string(),
    scopes: z.array(z.enum(tokenScopes)).nullable(),
    admin: z.boolean(),
  }),
  AdminUsage: z.object({
    period: z.object({ days: z.number().int(), from: z.string(), to: z.string() }),
    profiles: z.enum(['clerk', 'unavailable']),
    totals: z.object({
      users: z.number().int(),
      activeUsers: z.number().int(),
      newUsers: z.number().int(),
      opened: z.number().int(),
      finished: z.number().int(),
      saved: z.number().int(),
      searches: z.number().int(),
    }),
    daily: z.array(
      z.object({
        date: z.string(),
        activeUsers: z.number().int(),
        opened: z.number().int(),
        finished: z.number().int(),
        saved: z.number().int(),
      })
    ),
    users: z.array(
      z.object({
        id: z.string(),
        admin: z.boolean(),
        name: z.string().nullable(),
        email: z.string().nullable(),
        signedUpAt: z.string().nullable(),
        lastSignInAt: z.string().nullable(),
        firstSeenAt: z.string().nullable(),
        lastActiveAt: z.string().nullable(),
        period: z.object({
          daysActive: z.number().int(),
          sessions: z.number().int(),
          shown: z.number().int(),
          opened: z.number().int(),
          finished: z.number().int(),
          saved: z.number().int(),
          triaged: z.number().int(),
          searches: z.number().int(),
          bySource: z.object({
            app: z.number().int(),
            web: z.number().int(),
            mcp: z.number().int(),
          }),
          errors: z.number().int(),
          crashes: z.number().int(),
          hangs: z.number().int(),
        }),
        app: appVersionSchema.nullable(),
        library: z.object({
          saved: z.number().int(),
          inbox: z.number().int(),
          subscriptions: z.number().int(),
        }),
        homeEditionAt: z.string().nullable(),
      })
    ),
  }),
  AdminTimeline: z.object({
    owner: z.string(),
    period: z.object({ days: z.number().int(), from: z.string(), to: z.string() }),
    truncated: z.boolean(),
    app: appVersionSchema.extend({ seenAt: z.string() }).nullable(),
    onboarding: z.object({
      steps: z.array(z.object({ step: z.string(), at: z.string() })),
      lastStep: z.string().nullable(),
      ended: z
        .object({ at: z.string(), action: z.string(), step: z.string().nullable() })
        .nullable(),
    }),
    following: z.array(
      z.object({
        name: z.string().nullable(),
        platform: z.string(),
        url: z.string(),
        active: z.boolean(),
        autoSave: z.boolean(),
        followedAt: z.string(),
      })
    ),
    problems: z.object({
      crashes: z.number().int(),
      hangs: z.number().int(),
      otherDiagnostics: z.number().int(),
      errors: z.number().int(),
      recent: z.array(timelineEventSchema),
    }),
    sessions: z.array(
      z.object({
        startedAt: z.string(),
        endedAt: z.string(),
        seconds: z.number().int(),
        source: z.string(),
        appVersion: z.string().nullable(),
        screens: z.array(z.string()),
        counts: z.object({
          shown: z.number().int(),
          opened: z.number().int(),
          progressed: z.number().int(),
          finished: z.number().int(),
          saved: z.number().int(),
          triaged: z.number().int(),
          searches: z.number().int(),
          errors: z.number().int(),
        }),
        events: z.array(timelineEventSchema),
      })
    ),
  }),
  AdminContent: z.object({
    owner: z.string(),
    period: z.object({ days: z.number().int(), from: z.string(), to: z.string() }),
    titles: z.enum(['shown', 'hidden']),
    totals: z.object({
      inbox: z.number().int(),
      starterWaiting: z.number().int(),
      saved: z.number().int(),
      archived: z.number().int(),
      dismissed: z.number().int(),
      following: z.number().int(),
      period: z.object({
        arrived: z.number().int(),
        fromSubscriptions: z.number().int(),
        saved: z.number().int(),
        dismissed: z.number().int(),
        opened: z.number().int(),
      }),
    }),
    subscriptions: z.array(
      z.object({
        name: z.string().nullable(),
        platform: z.string(),
        url: z.string(),
        active: z.boolean(),
        autoSave: z.boolean(),
        followedAt: z.string(),
        lastCheckedAt: z.string().nullable(),
        lastError: z.string().nullable(),
        delivered: z.object({
          total: z.number().int(),
          inPeriod: z.number().int(),
          lastArrivalAt: z.string().nullable(),
        }),
        now: z.object({
          inbox: z.number().int(),
          starter: z.number().int(),
          saved: z.number().int(),
          dismissed: z.number().int(),
        }),
        opened: z.number().int(),
      })
    ),
    incoming: z.array(adminItemSchema),
    inbox: z.array(adminItemSchema),
    saves: z.array(adminItemSchema),
    home: z.object({
      editionId: z.string().nullable(),
      generatedAt: z.string().nullable(),
      builtBy: z.enum(['starter', 'daily', 'agent', 'unknown']).nullable(),
      storedItems: z.number().int(),
      sections: z.array(
        z.object({
          kind: z.string(),
          title: z.string(),
          backlog: z.number().int(),
          items: z.array(adminItemSchema),
        })
      ),
    }),
    homeRuns: z.object({
      daily: z
        .object({
          day: z.string(),
          status: z.string(),
          ranAt: z.string(),
          model: z.string().nullable(),
          error: z.string().nullable(),
        })
        .nullable(),
      starter: z
        .object({
          firstBuiltAt: z.string(),
          lastBuiltAt: z.string(),
          pushes: z.number().int(),
          lastPushAt: z.string().nullable(),
          lastError: z.string().nullable(),
        })
        .nullable(),
    }),
  }),
  Error: z.object({
    error: z.object({
      code: z.string(),
      message: z.string(),
      requestId: z.string().optional(),
      details: z.unknown().optional(),
      retryable: z.boolean().optional(),
    }),
  }),
};
for (const [name, schema] of Object.entries(fieldValueSchemas))
  if (schema) schemaSources[`Field_${name}`] = schema;

interface Operation {
  method: string;
  path: string;
  summary: string;
  input?: string;
  output?: string;
  status?: number;
  query?: { name: string; schema: Json; description?: string; required?: boolean }[];
  /** Needs no bearer token (the record-scoped image proxy). */
  public?: boolean;
  /** Success body is binary with this media type instead of JSON. */
  binary?: string;
  /** The request body may be left out. */
  optionalInput?: boolean;
}
const operations: Operation[] = [];
const op = (
  method: string,
  path: string,
  summary: string,
  input?: string,
  output?: string,
  status = 200
) => {
  const value: Operation = { method, path, summary, input, output, status };
  operations.push(value);
  return value;
};
const p = '/v1';
op(
  'get',
  '/health',
  'Check database connectivity and identify the serving Worker version',
  undefined,
  'Health'
);
op('get', `${p}/me`, 'Authenticated identity', undefined, 'Me');
Object.assign(
  op(
    'get',
    `${p}/img/items/{itemId}/{kind}`,
    "Fetch an item's stored cover (kind `thumbnail`) or creator avatar (kind `creator`) through the image proxy. Public, because an <img> cannot send a bearer token: only the image already stored for the item is fetched, and nothing but its bytes is returned. 404 for an unknown item or one without that image"
  ),
  {
    public: true,
    binary: 'image/*',
    query: [
      {
        name: 'v',
        schema: { type: 'string' },
        description:
          'Cache-buster issued in API responses (a hash prefix of the stored image URL). Ignored by the route.',
      },
    ],
  } satisfies Partial<Operation>
);
Object.assign(
  op(
    'get',
    `${p}/img/people/{key}`,
    "Fetch a person's photo, found on the web for the shared People profiles, through the image proxy. Public, because an <img> cannot send a bearer token: only the photo already stored for that person is fetched. 404 when there is none"
  ),
  {
    public: true,
    binary: 'image/*',
    query: [
      {
        name: 'v',
        schema: { type: 'string' },
        description: 'Cache-buster issued in API responses. Ignored by the route.',
      },
    ],
  } satisfies Partial<Operation>
);
Object.assign(
  op(
    'get',
    `${p}/img/x/{handle}`,
    'Fetch the X profile picture stored for a handle People shows, through the image proxy. Public, because an <img> cannot send a bearer token: only the avatar already stored for that handle is fetched. 404 when there is none'
  ),
  {
    public: true,
    binary: 'image/*',
    query: [
      {
        name: 'v',
        schema: { type: 'string' },
        description: 'Cache-buster issued in API responses. Ignored by the route.',
      },
    ],
  } satisfies Partial<Operation>
);
op('get', `${p}/home`, 'Read the current personal Home edition', undefined, 'Home');
Object.assign(
  op(
    'get',
    `${p}/home/pick`,
    'Pick for me: one open save at random, never a finished or archived one',
    undefined,
    'HomePick'
  ),
  {
    query: [
      {
        name: 'type',
        schema: { type: 'string' },
        description: 'Comma-separated content types to pick from; everything by default',
      },
      {
        name: 'seen',
        schema: { type: 'string' },
        description:
          'Comma-separated ids already shown, oldest first (at most 100); they come round again only once everything has been shown',
      },
    ],
  } satisfies Partial<Operation>
);
Object.assign(
  op(
    'get',
    `${p}/home/mood`,
    'Pick for me by swiping: each answer narrows the open saves to what the reader is in the mood for',
    undefined,
    'HomeMood'
  ),
  {
    query: [
      {
        name: 'type',
        schema: { type: 'string' },
        description: 'Comma-separated content types to pick from; everything by default',
      },
      {
        name: 'seed',
        schema: { type: 'integer', minimum: 0, maximum: 999999 },
        description: 'Which deck: the same seed and swipes lead to the same place',
      },
      {
        name: 'swipes',
        schema: { type: 'string' },
        description:
          'Every answer so far, oldest first, as comma-separated `<item id>:like` or `<item id>:pass` (at most 60)',
      },
    ],
  } satisfies Partial<Operation>
);
op(
  'post',
  `${p}/home/preview`,
  'Preview a draft against live personal item state',
  'HomeDraft',
  'Home'
);
Object.assign(
  op(
    'get',
    `${p}/home/candidates`,
    'Compact eligible saves, their place on Home and the current edition, for building the next edition',
    undefined,
    'HomeCandidates'
  ),
  {
    query: [
      {
        name: 'days',
        schema: { type: 'integer', minimum: 7, maximum: 730, default: 120 },
        description: 'How far back saves are read',
      },
      {
        name: 'limit',
        schema: { type: 'integer', minimum: 1, maximum: 400, default: 250 },
        description: 'Most saves read from the window, newest first',
      },
      {
        name: 'include',
        schema: { type: 'string', enum: ['about'] },
        description: "`about` adds each row's short summary (off by default)",
      },
    ],
  } satisfies Partial<Operation>
);
op(
  'put',
  `${p}/home/edition`,
  'Atomically replace the current personal Home edition',
  'HomePublishInput',
  'HomePublished'
);
op('get', `${p}/zines`, "The owner's zines, most recently changed first", undefined, 'ZineList');
op('post', `${p}/zines`, 'Start a zine (a draft)', 'ZineCreate', 'Zine', 201);
op('get', `${p}/zines/{zineId}`, 'A zine draft with its sections and cards', undefined, 'Zine');
op(
  'patch',
  `${p}/zines/{zineId}`,
  "Change a draft's title, intro or sections (sections are replaced whole)",
  'ZineUpdate',
  'Zine'
);
op('delete', `${p}/zines/{zineId}`, 'Delete a zine and its link', undefined, undefined, 204);
op(
  'post',
  `${p}/zines/{zineId}/publish`,
  'Freeze the draft as it is now behind a link; publishing again keeps the link',
  'ZinePublishInput',
  'ZineSummary'
);
op(
  'post',
  `${p}/zines/{zineId}/unpublish`,
  'Stop every link working: the public one and each personal one',
  undefined,
  'ZineSummary'
);
op(
  'post',
  `${p}/zines/{zineId}/public-link`,
  'Make the reusable public link of a published zine (opening it connects nobody)',
  undefined,
  'ZineSummary'
);
op(
  'delete',
  `${p}/zines/{zineId}/public-link`,
  'Stop the public link working; personal links keep working',
  undefined,
  'ZineSummary'
);
op(
  'post',
  `${p}/zines/{zineId}/invites`,
  'A one-time personal link for one person: the first other person to open it signed in joins your circle and spends it',
  undefined,
  'ZineInvite',
  201
);
op(
  'post',
  `${p}/zine-links/{code}/open`,
  "Open a zine link signed in. A personal link is spent by its first reader, who joins its owner's circle; anyone else then gets 410 invite_spent with who it is from",
  'ZineLinkOpen',
  'SharedZine'
);
op('get', `${p}/circle`, 'The people in your circle', undefined, 'Circle');
Object.assign(
  op(
    'post',
    `${p}/items/{itemId}/share`,
    'A link to one item for anyone: the same link each time for the same item. It shows what the item is, never your saved date, progress or status, and stops working when the item is deleted',
    'ItemShareInput',
    'ItemShare'
  ),
  { optionalInput: true }
);
Object.assign(
  op(
    'get',
    `${p}/shared/items/{code}`,
    "An item link, for anyone holding it: the item's card as it is now, without the owner's state, and the sharer's name. 404 once the item is deleted",
    undefined,
    'SharedItem'
  ),
  { public: true } satisfies Partial<Operation>
);
op(
  'post',
  `${p}/zine-links/{code}/follow`,
  "Follow the sources behind a zine's cards (their shows, channels and publications), skipping ones you already follow. Only after opening the link, or for a public link",
  undefined,
  'ZineFollowResult'
);
op(
  'get',
  `${p}/zines-received`,
  'Zines others sent you that are still published, last received first',
  undefined,
  'ZinesReceived'
);
op(
  'post',
  `${p}/sources/follow`,
  'Follow several sources by address (creator page, channel or feed), skipping ones already followed. At most 150',
  'FollowRequest',
  'FollowResult'
);
op(
  'post',
  `${p}/sources/opml`,
  "Follow every feed in an OPML export (Overcast's Export OPML, other podcast apps and feed readers such as NetNewsWire). Up to 150 per request from offset; next is where the following batch starts, or null",
  'OpmlRequest',
  'OpmlResult'
);
op(
  'get',
  `${p}/following`,
  'What you follow: each active subscription with its source, newest first, and how many of its arrivals wait in the inbox',
  undefined,
  'Following'
);
Object.assign(
  op(
    'get',
    `${p}/following/site`,
    'Whether you follow the site or channel an address belongs to: the active subscription, or null',
    undefined,
    'FollowingSite'
  ),
  {
    query: [
      {
        name: 'url',
        schema: { type: 'string', format: 'uri', maxLength: 8192 },
        required: true,
        description: 'A post, or the page of a site or channel',
      },
    ],
  }
);
op(
  'get',
  `${p}/youtube/subscriptions`,
  'The channels you subscribe to on YouTube (needs the YouTube connection), with whether Zine follows each',
  undefined,
  'YouTubeSubscriptions'
);
Object.assign(
  op(
    'get',
    `${p}/people`,
    'The People tab: your inner circle and what passed between you, the people behind your subscriptions (Following) and everyone else behind your saves (Network). With `section`, one page of Following or Network; with `creator`, the people who make that show or channel; with `name` (repeatable), the people of those names (with `creator`, either)',
    undefined,
    'People'
  ),
  {
    query: [
      {
        name: 'section',
        schema: { type: 'string', enum: ['following', 'network'] },
        description: 'One section, paged',
      },
      {
        name: 'creator',
        schema: { type: 'string' },
        description: 'The people who make this creator (by the name items show)',
      },
      {
        name: 'name',
        schema: { type: 'string' },
        description:
          'A person by name, ignoring case, accents and titles; repeat for more (at most 40)',
      },
      {
        name: 'q',
        schema: { type: 'string', maxLength: 300 },
        description: 'People by the start of their names, those you follow first',
      },
      {
        name: 'limit',
        schema: { type: 'integer', minimum: 1, maximum: 200, default: 50 },
        description: 'Page size',
      },
      {
        name: 'cursor',
        schema: { type: 'string' },
        description: 'nextCursor from the previous page',
      },
    ],
  } satisfies Partial<Operation>
);
Object.assign(
  op(
    'get',
    `${p}/people/lately`,
    'Where the people in your People tab turned up in the last two weeks, newest first: guest spots (`appeared`), their own new things (`made`) and summaries that name them (`mentioned`), from your own Inbox and saves and from public sources (YouTube channels, Spotify shows) that any account’s subscriptions brought in, never saying whose. Clips of one guest spot and further mentions on one show fold into `more`. One entry per thing, with everyone on it in `people` (the lead, `person`, first); without `kind` or `person`, people’s own things are left to `kind=made`. On the first page, `rounds` holds people making the rounds (guest spots on three or more shows within ten days): why, the two most different episodes with a line each, and the rest; `rounds=1` leaves their guest spots out of `entries`, and `kind=rounds` gives only `rounds`. `posted`: the writing, and posts sharing a link, of people you follow on Bluesky, Mastodon or their blog, at most one per person a day (on one person’s timeline only with `kind=posted`)',
    undefined,
    'PeopleLately'
  ),
  {
    query: [
      {
        name: 'kind',
        schema: { type: 'string', enum: ['appeared', 'made', 'mentioned', 'rounds', 'posted'] },
        description: 'Only this kind (`rounds`: only `rounds`, no entries)',
      },
      {
        name: 'rounds',
        schema: { type: 'string', enum: ['0', '1'] },
        description: '`1`: the client shows `rounds` cards, so their guest spots leave `entries`',
      },
      {
        name: 'person',
        schema: { type: 'string' },
        description: 'Only this person (a person id)',
      },
      {
        name: 'limit',
        schema: { type: 'integer', minimum: 1, maximum: 100, default: 50 },
        description: 'Page size',
      },
      {
        name: 'cursor',
        schema: { type: 'string' },
        description: 'nextCursor from the previous page',
      },
    ],
  } satisfies Partial<Operation>
);
op(
  'get',
  `${p}/people/lately/picks`,
  'At most three Lately picks from the last week for Home, one per person; someone making the rounds gets one, labelled `rounds` with how many shows',
  undefined,
  'PeopleLatelyPicks'
);
op(
  'get',
  `${p}/people/suggestions`,
  'People to follow, through people you follow: people with conversations (guest spots, co-hosting, shared titles) with two or more of them, heaviest first, each with a reason in plain words. At most 10, only people with a picture',
  undefined,
  'PeopleSuggestions'
);
op(
  'get',
  `${p}/people/{personId}/connections`,
  'Who a person talks to: up to 7 people they have conversations with (from public guest spots, co-hosted shows and titles naming them together, plus your own saves and Inbox), the hosts who keep having them on, and people to follow through them. `personId` is set when the person is in your People',
  undefined,
  'PersonConnections'
);
op(
  'get',
  `${p}/people/{personId}`,
  'A person: what they make, their socials and likely duplicates',
  undefined,
  'PersonDetail'
);
Object.assign(
  op(
    'get',
    `${p}/people/{personId}/posts`,
    'In their own words: the person’s own public posts (Bluesky, Mastodon) and writing (their blog’s or newsletter’s feed), newest first, with the accounts read (`sources`) and the platforms they are on that Zine cannot read (`unsupported`: X, Threads, Instagram, LinkedIn, TikTok). Posts are kept 30 days, writing 180',
    undefined,
    'PersonPosts'
  ),
  {
    query: [
      {
        name: 'kind',
        schema: { type: 'string', enum: ['post', 'writing'] },
        description: 'Only posts or only writing',
      },
      {
        name: 'limit',
        schema: { type: 'integer', minimum: 1, maximum: 50, default: 20 },
        description: 'Page size',
      },
      {
        name: 'cursor',
        schema: { type: 'string' },
        description: 'nextCursor from the previous page',
      },
    ],
  } satisfies Partial<Operation>
);
op(
  'patch',
  `${p}/people/{personId}`,
  'Rename a person, or hide them from People',
  'PersonUpdate',
  'PersonDetail'
);
op(
  'post',
  `${p}/people/{personId}/merge`,
  'Make another person part of this one',
  'PersonOther',
  'PersonDetail'
);
op(
  'post',
  `${p}/people/{personId}/split`,
  'Say another person is not this one, so they are never joined or suggested',
  'PersonOther',
  'PersonDetail'
);
op(
  'post',
  `${p}/people/{personId}/creators`,
  'Link a show, channel or blog in your library to this person, or unlink one',
  'PersonCreatorChange',
  'PersonDetail'
);
op(
  'post',
  `${p}/people/{personId}/refresh`,
  'Look again: ask Claude to redo this person and the shows they make on the next background run (socials within the daily cap)',
  undefined,
  'PersonDetail'
);
op(
  'put',
  `${p}/people/{personId}/follow`,
  'Follow a person everywhere: their guest spots and talks on any show, found by name, arrive in your Inbox marked with why (at most one push a day for a guest spot, never at night). Also changes what following brings; the body is optional',
  'PersonFollow',
  'PersonDetail'
);
op(
  'post',
  `${p}/people/appearances/not-them`,
  'Not an appearance: the item is not the person you follow taking part. Records it for you, dismisses the item if it waits in the Inbox, and when a follow brought it, stops that follow bringing anything more from that channel or show',
  'PersonNotThem',
  'PersonNotThemResult'
);
op(
  'delete',
  `${p}/people/{personId}/follow`,
  'Stop following a person everywhere; what already arrived stays',
  undefined,
  'PersonDetail'
);
op(
  'post',
  `${p}/people/{personId}/links`,
  'Add or remove a social profile link (X, Instagram, Threads, LinkedIn, TikTok, Bluesky)',
  'PersonLinkChange',
  'PersonDetail'
);
Object.assign(
  op(
    'get',
    `${p}/shared/zines/{slug}`,
    'A zine link, for anyone holding it. A public link gives the published copy (no owner id or personal state; cards whose items were deleted are left out); a personal link gives only its title, author and whether it is spent',
    undefined,
    'SharedZine'
  ),
  { public: true } satisfies Partial<Operation>
);
op(
  'post',
  `${p}/ops/index/rebuild`,
  'Rebuild owner search vectors from authoritative retained material',
  undefined,
  'IndexRebuild',
  202
);
op(
  'post',
  `${p}/webhooks/{hookId}/dispatch`,
  'Dispatch up to five due deliveries; normal retry timing applies',
  undefined,
  'WebhookDispatch',
  202
);
op(
  'get',
  `${p}/events`,
  'Replay owner change events within 30-day retention',
  undefined,
  'EventPage'
);
op(
  'post',
  `${p}/webhooks`,
  'Create signed webhook; signing secret is revealed once',
  'WebhookInput',
  'WebhookCreated',
  201
);
op('get', `${p}/webhooks`, 'List owned webhook metadata', undefined, 'WebhookList');
op(
  'patch',
  `${p}/webhooks/{hookId}`,
  'Enable or disable delivery; pending work is cancelled',
  'WebhookPatch',
  'Webhook'
);
op(
  'delete',
  `${p}/webhooks/{hookId}`,
  'Remove webhook and its deliveries',
  undefined,
  undefined,
  204
);
op(
  'get',
  `${p}/webhooks/{hookId}/deliveries`,
  'Page owned delivery status',
  undefined,
  'WebhookDeliveries'
);
op(
  'post',
  `${p}/webhooks/{hookId}/deliveries/{deliveryId}/retry`,
  'Retry a failed owned delivery',
  undefined,
  'DeliveryRetry'
);

op(
  'get',
  `${p}/ops/status`,
  'Owner queue, subscriptions, usage and shared cron status',
  undefined,
  'OperationalStatus'
);
op('get', `${p}/ops/usage`, 'Current owner and caller usage windows', undefined, 'Usage');
op(
  'get',
  `${p}/ops/people-pictures`,
  'Shared X-picture lookups: counts and error codes, no handles',
  undefined,
  'PeoplePictures'
);
op(
  'get',
  `${p}/ops/people-finder`,
  'The appearance finder for people followed everywhere: names searched, appearances kept and YouTube searches today against the cap; counts only, no names',
  undefined,
  'PeopleFinder'
);
op('get', `${p}/ops/alerts`, 'Durable owner alert lifecycle', undefined, 'OperationalAlerts');
op('post', `${p}/ops/check`, 'Evaluate and persist owner alerts', undefined, 'OperationalCheck');
op(
  'get',
  `${p}/ops/legacy-sync`,
  'Cursor, last run and skipped rows of the one-way sync from the previous app',
  undefined,
  'LegacySyncStatus'
);
op(
  'post',
  `${p}/ops/legacy-sync`,
  'Run the previous-app sync now; a dry run by default, which reports without writing',
  'LegacySyncInput',
  'LegacySyncResult'
);
op(
  'post',
  `${p}/saves`,
  'Durably save a reference; safe retries use Idempotency-Key',
  'SaveInput',
  'SaveReceipt',
  201
);
op(
  'post',
  `${p}/saves/preview`,
  'Preview a URL before saving it: the identity a save would use, metadata Zine holds or can fetch within a few seconds (nulls when it cannot), and the existing item if already saved. Writes nothing. `sharedText` only fills a missing title or description and is never stored',
  'SavePreviewInput',
  'SavePreview'
);
op(
  'get',
  `${p}/tags`,
  'List the distinct tags on non-deleted items with their counts, most used first, then by name',
  undefined,
  'TagList'
);
const creators = op(
  'get',
  `${p}/creators`,
  'List the creators of saved and inbox items, grouped by the creator name each item shows (the `creator` filter of /v1/items), with counts, image and subscription',
  undefined,
  'CreatorList'
);
const library = op(
  'get',
  `${p}/library`,
  'Library counts: open saves, in progress, finished, archived, inbox, creators, tags and collections, plus saved items by type',
  undefined,
  'Library'
);
const browse = op(
  'get',
  `${p}/items`,
  'Browse and filter personal items; defaults to all saved items including archived',
  undefined,
  'ItemList'
);
op(
  'post',
  `${p}/items/search`,
  'Keyword, semantic or hybrid retrieval with accessible evidence. `instant` is for searching as someone types: every word must match, the last may be unfinished, and titles and creators come before text',
  'SearchInput',
  'SearchResult'
);
const opened = op(
  'get',
  `${p}/items/opened`,
  'Recently opened open items (saved or in the inbox, not archived or finished unless included), newest open first',
  undefined,
  'OpenedItemList'
);
Object.assign(
  op(
    'post',
    `${p}/items/{itemId}/opened`,
    'Record that the owner opened the item where it lives; the latest open is kept. An optional body says where it was opened from (surface, section, position, edition, destination) for usage history. An open sent late carries `openedAt`, and `openId` so a retry counts once',
    'OpenContext',
    'OpenRecorded'
  ),
  { optionalInput: true }
);
op(
  'post',
  `${p}/devices`,
  "Register this device's APNs token for push notifications (alerts). Re-registering a token updates it, including moving it to the signed-in account",
  'DeviceInput',
  'Device'
);
op(
  'delete',
  `${p}/devices/{deviceId}`,
  'Stop push notifications to a device',
  undefined,
  undefined,
  204
);
op(
  'post',
  `${p}/devices/test`,
  "Send a test notification to the owner's devices; 503 push_not_configured when the service has no APNs key",
  undefined,
  'PushResult'
);
op(
  'get',
  `${p}/stats`,
  'Admin only (404 for other accounts). Usage over the last `days` (1 to 365, default 7) from the usage history: activity totals, backlog change, Inbox triage, Home opens by section, opens and finishes by type, top creators and a per-day series',
  undefined,
  'Stats'
);
op(
  'get',
  `${p}/status`,
  "Admin only (404 for other accounts). The owner's service status: open and recent alerts, scheduler, jobs, subscriptions, Home edition and push devices",
  undefined,
  'OwnerStatus'
);
op(
  'get',
  `${p}/admin/usage`,
  'Admin only (404 for other accounts). Usage across every account over the last `days` (1 to 365, default 7): totals, a per-day series of active accounts, opens, finishes and saves, and one row per account with its activity, library size and Clerk name and email when available',
  undefined,
  'AdminUsage'
);
op(
  'get',
  `${p}/admin/users/{owner}/stats`,
  "Admin only. One account's usage over the last `days`, the same shape as /v1/stats",
  undefined,
  'Stats'
);
op(
  'get',
  `${p}/admin/users/{owner}/timeline`,
  "Admin only. One account's sessions over the last `days` (1 to 365, default 7), newest first, each with its length, app version, screens in order and events (items by content type and creator, never titles), plus first-run steps, followed sources, app version and device, and crash, hang and failed-request reports",
  undefined,
  'AdminTimeline'
);
op(
  'get',
  `${p}/admin/users/{owner}/content`,
  "Admin only. What one account holds and what is reaching it: Inbox, starter, saved and dismissed totals, each followed source with what it delivered in the last `days` and overall and what became of it, the newest arrivals, the Inbox as it stands, the newest saves (100 each), and the current Home edition with its sections and items. Items show content type, creator, source and state; `title` is null unless the Worker's ADMIN_ITEM_TITLES is on",
  undefined,
  'AdminContent'
);
op(
  'get',
  `${p}/admin/users/{owner}/status`,
  "Admin only. One account's service status, the same shape as /v1/status",
  undefined,
  'OwnerStatus'
);
op(
  'post',
  `${p}/activity`,
  'Record app usage events (session started, screen viewed, card shown, progress milestone, search run, app backgrounded, first-run step, failed request, crash or hang report) in batches of up to 100. Event ids make retries safe; item events for items the owner does not have are ignored. Holds ids, labels and numbers only',
  'ActivityBatch',
  'ActivityReceipt'
);
op(
  'get',
  `${p}/items/{itemId}`,
  'Retrieve personal state and accessible content information',
  undefined,
  'Item'
);
op(
  'patch',
  `${p}/items/{itemId}`,
  'Change lifecycle, archive state or tags',
  'ItemPatch',
  'ItemPatchResult'
);
op(
  'delete',
  `${p}/items/{itemId}`,
  'Remove personal data and retain automatic-ingestion suppression',
  undefined,
  undefined,
  204
);
op(
  'patch',
  `${p}/items/{itemId}/progress`,
  'Update position and completion independently',
  'ProgressInput',
  'Progress'
);
op(
  'get',
  `${p}/items/{itemId}/books`,
  'The books a save names, matched to a catalogue, or for a book the saves it came from and its audiobook',
  undefined,
  'ItemBooks'
);
op(
  'get',
  `${p}/books/search`,
  'Search the book catalogues by title or author (`q`)',
  undefined,
  'BookSearch'
);
op(
  'get',
  `${p}/books`,
  'Find your own books by title or author (`q`), whichever shop they came from',
  undefined,
  'OwnBooks'
);
op(
  'post',
  `${p}/books`,
  'Add a catalogue book (`bookId`) in a reading state, or move a book you already have (`bookId` or `itemId`) there',
  'BookSaveInput',
  'BookSaved',
  201
);
op(
  'post',
  `${p}/items/{itemId}/relationships`,
  'Record a private relationship without merging or automatically saving the target',
  'RelationshipInput',
  'RelationshipCreated',
  201
);
op(
  'get',
  `${p}/items/{itemId}/relationships`,
  'Page incoming and outgoing private content relationships',
  undefined,
  'RelationshipList'
);
op(
  'patch',
  `${p}/items/{itemId}/relationships/{relationshipId}`,
  'Replace the provenance of your own relationship contribution',
  'RelationshipUpdate',
  'RelationshipUpdated'
);
op(
  'delete',
  `${p}/items/{itemId}/relationships/{relationshipId}`,
  'Remove an owned relationship',
  undefined,
  undefined,
  204
);
op(
  'post',
  `${p}/items/{itemId}/reconcile`,
  'Verify redirect or platform identity before privately reconciling duplicates; conflicting observations remain inspectable',
  'ReconciliationInput',
  'ReconciliationResult'
);
op(
  'get',
  `${p}/items/{itemId}/identity`,
  'Page private aliases that resolve to this canonical personal item',
  undefined,
  'IdentityAliases'
);
op(
  'get',
  `${p}/items/{itemId}/reconciliations`,
  'Page retained private reconciliation evidence and state-resolution receipts',
  undefined,
  'ReconciliationEvents'
);
op(
  'get',
  `${p}/items/{itemId}/reader`,
  'The article as typed reader blocks for a full-screen reader; older saves are read from the source on demand',
  undefined,
  'ReaderDocument'
);
for (const field of ['transcript', 'article', 'thread'])
  op(
    'get',
    `${p}/items/{itemId}/${field}`,
    `Retrieve accessible ${field}; distinguish pending, failed and unavailable`,
    undefined,
    'Material'
  );
op(
  'get',
  `${p}/items/{itemId}/context`,
  'List accumulated personal context',
  undefined,
  'ContextList'
);
op(
  'post',
  `${p}/items/{itemId}/context`,
  'Append personal context',
  'ContextInput',
  'Context',
  201
);
op(
  'patch',
  `${p}/items/{itemId}/context/{entryId}`,
  'Edit personal context',
  'ContextPatch',
  'ContextPatchResult'
);
op(
  'delete',
  `${p}/items/{itemId}/context/{entryId}`,
  'Remove personal context',
  undefined,
  undefined,
  204
);
op(
  'get',
  `${p}/items/{itemId}/annotations`,
  'List notes, text highlights and timestamp annotations',
  undefined,
  'AnnotationList'
);
op(
  'post',
  `${p}/items/{itemId}/annotations`,
  'Add an annotation',
  'AnnotationInput',
  'Annotation',
  201
);
op(
  'patch',
  `${p}/items/{itemId}/annotations/{annotationId}`,
  'Replace an annotation',
  'AnnotationInput',
  'Annotation'
);
op(
  'delete',
  `${p}/items/{itemId}/annotations/{annotationId}`,
  'Remove an annotation',
  undefined,
  undefined,
  204
);
op('get', `${p}/collections`, 'List personal collections', undefined, 'CollectionList');
op(
  'post',
  `${p}/collections`,
  'Create a personal collection',
  'CollectionInput',
  'Collection',
  201
);
op(
  'get',
  `${p}/collections/{collectionId}`,
  'Retrieve a collection and its notes',
  undefined,
  'Collection'
);
op(
  'patch',
  `${p}/collections/{collectionId}`,
  'Update collection name or description',
  'CollectionPatch',
  'Collection'
);
op(
  'delete',
  `${p}/collections/{collectionId}`,
  'Delete a collection while retaining its library items',
  undefined,
  undefined,
  204
);
op(
  'get',
  `${p}/collections/{collectionId}/items`,
  'Retrieve collection members in explicit order',
  undefined,
  'OrderedItems'
);
op(
  'put',
  `${p}/collections/{collectionId}/items/{itemId}`,
  'Add or reposition a saved item',
  'CollectionMembershipInput',
  'Membership'
);
op(
  'delete',
  `${p}/collections/{collectionId}/items/{itemId}`,
  'Remove membership without deleting the item',
  undefined,
  undefined,
  204
);
op(
  'post',
  `${p}/collections/{collectionId}/notes`,
  'Add collection context or synthesis with supporting item references',
  'CollectionNoteInput',
  'CollectionNote',
  201
);
op(
  'patch',
  `${p}/collections/{collectionId}/notes/{noteId}`,
  'Replace collection context or synthesis',
  'CollectionNoteInput',
  'CollectionNote'
);
op(
  'delete',
  `${p}/collections/{collectionId}/notes/{noteId}`,
  'Delete a collection note',
  undefined,
  undefined,
  204
);
op(
  'get',
  `${p}/items/{itemId}/enrichment`,
  'List visible contributions and their origins',
  undefined,
  'ContributionList'
);
op(
  'post',
  `${p}/items/{itemId}/enrichment`,
  'Contribute private information with provenance',
  'ContributionInput',
  'ContributionReceipt',
  201
);
op(
  'put',
  `${p}/items/{itemId}/enrichment/{contributionId}`,
  'Correct a contribution owned by the same contributing experience',
  'ContributionInput',
  'ContributionReceipt'
);
op(
  'get',
  `${p}/items/{itemId}/enrichment/{contributionId}`,
  'Read a visible contribution including large material',
  undefined,
  'Contribution'
);
op(
  'post',
  `${p}/items/{itemId}/enrichment/retry`,
  'Request new enrichment without changing lifecycle',
  undefined,
  'Pending',
  202
);
op(
  'get',
  `${p}/items/{itemId}/jobs`,
  'Inspect background work for an owned item',
  undefined,
  'JobList'
);
op('get', `${p}/jobs/{jobId}`, 'Inspect an owned background job', undefined, 'Job');
op(
  'post',
  `${p}/jobs/{jobId}/retry`,
  'Retry failed work without reviving deleted generations',
  undefined,
  'Pending',
  202
);
op(
  'post',
  `${p}/sources/resolve`,
  'Resolve a source and its available delivery routes',
  'SourceResolveInput',
  'Source'
);
op('get', `${p}/sources`, 'List resolved sources', undefined, 'SourceList');
op(
  'get',
  `${p}/sources/{sourceId}`,
  'Retrieve an owned source and delivery routes',
  undefined,
  'Source'
);
op(
  'post',
  `${p}/subscriptions`,
  'Subscribe: latest matching item, then future intake. A route already subscribed to keeps its one subscription and settings',
  'SubscriptionInput',
  'SubscriptionCreated',
  201
);
op('get', `${p}/subscriptions`, 'List subscriptions', undefined, 'SubscriptionList');
op(
  'get',
  `${p}/subscriptions/{subscriptionId}`,
  'Inspect subscription state',
  undefined,
  'Subscription'
);
op(
  'patch',
  `${p}/subscriptions/{subscriptionId}`,
  'Change future selection and saving behavior',
  'SubscriptionPatch',
  'Subscription'
);
op(
  'delete',
  `${p}/subscriptions/{subscriptionId}`,
  'Unsubscribe while retaining existing items',
  undefined,
  undefined,
  204
);
op(
  'post',
  `${p}/subscriptions/{subscriptionId}/sync`,
  'Request subscription intake',
  undefined,
  'Pending',
  202
);
op(
  'post',
  `${p}/tokens`,
  'Issue a one-time API credential; interactive login required',
  'TokenInput',
  'TokenCreated',
  201
);
op(
  'get',
  `${p}/tokens`,
  'List credential metadata; interactive login required',
  undefined,
  'TokenList'
);
op(
  'delete',
  `${p}/tokens/{tokenId}`,
  'Revoke an API credential immediately',
  undefined,
  undefined,
  204
);

op(
  'get',
  `${p}/connections`,
  'List connected provider status without credentials',
  undefined,
  'ConnectionList'
);
op(
  'put',
  `${p}/connections/google`,
  'Validate and store an existing Google grant; interactive login required',
  'GoogleCredentialInput',
  'ConnectionResult'
);
op(
  'post',
  `${p}/connections/{provider}/authorization-code`,
  'Exchange a PKCE authorization code from the app for this owner (google, spotify or x); interactive login required',
  'AuthorizationCodeInput',
  'ConnectionGrantResult'
);
op(
  'delete',
  `${p}/connections/{provider}`,
  'Disconnect a provider from this service without revoking other installations; its import pauses',
  undefined,
  undefined,
  204
);
op(
  'get',
  `${p}/imports`,
  'List library imports (Spotify saved episodes, the YouTube Zine playlist, X bookmarks)',
  undefined,
  'ImportList'
);
op(
  'put',
  `${p}/imports/{provider}`,
  'Start or restart importing saves from spotify, youtube or x into the library at their saved date; interactive login required',
  'ImportSettingsInput',
  'ImportResult'
);
op(
  'post',
  `${p}/imports/{provider}/sync`,
  'Queue an import poll now',
  undefined,
  'ImportSyncQueued',
  202
);
op(
  'delete',
  `${p}/imports/{provider}`,
  'Stop an import; imported items stay in the library',
  undefined,
  undefined,
  204
);

op('get', `${p}/export`, 'Get a live portable-data export manifest', undefined, 'ExportManifest');
op(
  'get',
  `${p}/export/{section}`,
  'Page private account data including retained enrichment material',
  undefined,
  'ExportPage'
);
op(
  'delete',
  `${p}/account/data`,
  'Erase this service account data and revoke API credentials; interactive login required',
  undefined,
  'DataErased'
);

op(
  'get',
  `${p}/items/{itemId}/members`,
  'Read platform collection members without saving or subscribing to them',
  undefined,
  'MemberPage'
);

const pageParams = [
  { name: 'limit', schema: { type: 'integer', minimum: 1, maximum: 100, default: 50 } },
  { name: 'cursor', schema: { type: 'string' } },
];
const typeParam = {
  name: 'type',
  schema: { type: 'string' },
  description: 'Comma-separated content types; any value matches.',
};
creators.query = [
  ...pageParams,
  {
    name: 'sort',
    schema: { type: 'string', enum: ['recent', 'count', 'name'], default: 'recent' },
  },
  {
    name: 'name',
    schema: { type: 'string', maxLength: 300 },
    description: 'Exact creator display name; returns that creator or none.',
  },
  {
    name: 'q',
    schema: { type: 'string', maxLength: 300 },
    description: 'Creators with a word starting with each word asked, ignoring case and accents.',
  },
  {
    name: 'saved',
    schema: { type: 'string', enum: ['true', 'false', 'archived'] },
    description:
      'true: only saves that are not archived are listed and counted, not the inbox. archived: only archived saves.',
  },
  typeParam,
];
opened.query = [
  {
    name: 'limit',
    schema: { type: 'integer', minimum: 1, maximum: 50, default: 20 },
  },
  {
    name: 'include',
    schema: { type: 'string' },
    description:
      'Comma-separated: `finished` also lists archived and finished items; `readMinutes` adds `content.readMinutes` to fully retained articles.',
  },
];
library.query = [
  { ...typeParam, description: 'Comma-separated content types; narrows every count.' },
];
browse.query = [
  ...pageParams,
  ...['type', 'platform', 'tag', 'collectionId', 'subscriptionId', 'sourceId'].map((name) => ({
    name,
    schema: { type: 'string' },
    description: 'Comma-separated values; any value matches within a filter.',
  })),
  {
    name: 'status',
    schema: { type: 'string', enum: ['saved', 'received', 'dismissed'], default: 'saved' },
  },
  {
    name: 'creator',
    schema: { type: 'string', maxLength: 300 },
    description:
      'Exact creator name as the item shows it. Combine with platform to stay on one service.',
  },
  { name: 'archived', schema: { type: 'boolean' } },
  { name: 'completed', schema: { type: 'boolean' } },
  { name: 'started', schema: { type: 'boolean' } },
  {
    name: 'total',
    schema: { type: 'boolean' },
    description: 'true: adds `total`, how many items the filters match whatever the page.',
  },
  { name: 'tagMatch', schema: { type: 'string', enum: ['any', 'all'], default: 'any' } },
  {
    name: 'order',
    schema: { type: 'string', enum: [...ITEM_ORDERS] },
    description:
      '`newest` is `desc` and `oldest` is `asc`. Without it, dates list newest first; title, creator and length list ascending. A cursor belongs to its sort and order.',
  },
  {
    name: 'sort',
    schema: { type: 'string', enum: [...ITEM_SORTS], default: 'saved' },
    description:
      'What the order is of. `saved` is when the item was saved (received, for the inbox); `length` is the running time of audio and video. Items without the value come last either way.',
  },
  ...['savedAfter', 'savedBefore'].map((name) => ({
    name,
    schema: { type: 'string', format: 'date-time' },
  })),
  { name: 'url', schema: { type: 'string', format: 'uri' } },
  {
    name: 'include',
    schema: { type: 'string' },
    description:
      'Comma-separated: `post` adds content.post to posts, with the handle, the words, an article headline and what the picture is; `readMinutes` adds `content.readMinutes` to fully retained articles.',
  },
];
for (const operation of operations) {
  if (
    operation.method === 'get' &&
    [
      '/v1/collections',
      '/v1/sources',
      '/v1/subscriptions',
      '/v1/collections/{collectionId}/items',
      '/v1/items/{itemId}/identity',
      '/v1/items/{itemId}/reconciliations',
      '/v1/items/{itemId}/relationships',
    ].includes(operation.path)
  )
    operation.query = [...pageParams];
  if (operation.path === '/v1/items/{itemId}/relationships' && operation.method === 'get')
    operation.query = [
      ...pageParams,
      {
        name: 'direction',
        schema: { type: 'string', enum: ['both', 'incoming', 'outgoing'], default: 'both' },
      },
    ];
  if (
    operation.path === '/v1/books/search' ||
    (operation.path === '/v1/books' && operation.method === 'get')
  )
    operation.query = [
      { name: 'q', schema: { type: 'string', minLength: 2, maxLength: 200 }, required: true },
    ];
  if (operation.path === '/v1/items/{itemId}' && operation.method === 'get')
    operation.query = [
      {
        name: 'include',
        schema: { type: 'string' },
        description: 'Comma-separated transcript, article, thread, members or structuredData.',
      },
    ];
}

let cached: Json | undefined;
export function responseContract(method: string, path: string, status: number) {
  const operation = operations.find(
    (operation) => operation.method === method.toLowerCase() && operation.path === path
  );
  if (!operation?.output || status >= 400) return status >= 400 ? schemaSources.Error : undefined;
  return schemaSources[operation.output];
}
export function openApiDocument(): Json {
  if (cached) return cached;
  const schemas: Record<string, unknown> = {};
  const normalize = (value: unknown, name: string): unknown => {
    if (Array.isArray(value)) return value.map((child) => normalize(child, name));
    if (!value || typeof value !== 'object') return value;
    return Object.fromEntries(
      Object.entries(value)
        .filter(([key]) => key !== '$schema' && key !== '$defs')
        .map(([key, child]) => [
          key,
          key === '$ref' && typeof child === 'string' && child.startsWith('#/$defs/')
            ? `#/components/schemas/${name}_${child.slice(8)}`
            : normalize(child, name),
        ])
    );
  };
  for (const [name, schema] of Object.entries(schemaSources)) {
    const converted = z.toJSONSchema(schema, { io: 'input', unrepresentable: 'any' }) as Json;
    schemas[name] = normalize(converted, name);
    for (const [def, value] of Object.entries((converted.$defs as Json) ?? {}))
      schemas[`${name}_${def}`] = normalize(value, name);
  }
  (schemas.RelationshipInput as Json).oneOf = [
    { required: ['targetItemId'], not: { required: ['targetUrl'] } },
    { required: ['targetUrl'], not: { required: ['targetItemId'] } },
  ];
  const contribution = schemas.ContributionInput as Json;
  contribution.allOf = Object.keys(fieldValueSchemas).map((field) => ({
    if: { properties: { field: { const: field } }, required: ['field'] },
    then: { properties: { value: { $ref: `#/components/schemas/Field_${field}` } } },
  }));
  const paths: Record<string, Record<string, unknown>> = {};
  for (const operation of operations) {
    const parameters: Json[] = [...operation.path.matchAll(/\{(\w+)\}/g)].map((match) => ({
      name: match[1],
      in: 'path',
      required: true,
      schema: { type: 'string' },
    }));
    for (const parameter of operation.query ?? [])
      parameters.push({ required: false, ...parameter, in: 'query' });
    if (operation.path === '/v1/saves')
      parameters.push({
        name: 'Idempotency-Key',
        in: 'header',
        required: false,
        schema: { type: 'string', maxLength: 200 },
        description:
          'Stable for a retry; a different payload with the same key returns 409. Deleted receipts return 410.',
      });
    const responses: Record<string, unknown> = {};
    for (const status of [401, 403, 404, 409, 410, 413, 415, 422, 429, 500, 503])
      responses[String(status)] = {
        description: `HTTP ${status}; machine-readable error code and request correlation`,
        content: { 'application/json': { schema: { $ref: '#/components/schemas/Error' } } },
      };
    if (operation.binary)
      responses['502'] = {
        description: 'HTTP 502; the source image was unreachable, not an image, or too large',
        content: { 'application/json': { schema: { $ref: '#/components/schemas/Error' } } },
      };
    const success = operation.binary
      ? {
          description: operation.summary,
          content: { [operation.binary]: { schema: { type: 'string', format: 'binary' } } },
        }
      : operation.output
        ? {
            description: operation.summary,
            content: {
              'application/json': { schema: { $ref: `#/components/schemas/${operation.output}` } },
            },
          }
        : { description: 'Completed; no response body' };
    responses[String(operation.status ?? 200)] = success;
    if (operation.path === '/v1/saves') responses['200'] = success;
    paths[operation.path] ??= {};
    paths[operation.path][operation.method] = {
      operationId: `${operation.method}_${operation.path.replace(/[^a-zA-Z0-9]+/g, '_')}`,
      summary: operation.summary,
      security: operation.path.startsWith('/v1/') && !operation.public ? [{ bearerAuth: [] }] : [],
      parameters,
      ...(operation.input
        ? {
            requestBody: {
              required: !operation.optionalInput,
              content: {
                'application/json': { schema: { $ref: `#/components/schemas/${operation.input}` } },
              },
            },
          }
        : {}),
      responses,
    };
  }
  cached = {
    openapi: '3.1.0',
    info: {
      title: 'Zine API',
      version: '0.1.0',
      description:
        'Independent rewrite. See verification ledger for implementation and acceptance status. Content stays at its source; personal state and accessible understanding are combined by this API.',
    },
    servers: [{ url: 'https://api-next.myzine.app' }, { url: 'http://localhost:8890' }],
    components: {
      securitySchemes: {
        bearerAuth: {
          type: 'http',
          scheme: 'bearer',
          description:
            'Verified interactive session or a Zine API token. Tokens are independently stored and revocable.',
        },
      },
      schemas,
    },
    paths,
  };
  return cached;
}
