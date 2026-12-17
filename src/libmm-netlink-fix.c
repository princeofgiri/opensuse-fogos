/*
 * libmm-netlink-fix: work around ModemManager 1.24.2 bugs on aarch64:
 *
 * 1. Use-after-free in mm-netlink.c transaction_complete() (upstream 9317cbc4):
 *    defer g_hash_table_remove() from return offsets 0x178918 / 0x1789ac.
 *
 * 2. Assertion failure in mm_iface_modem_count_bearers() on suspend:
 *      ERROR:../src/mm-iface-modem.c:6779: assertion failed: (max >= ctx.count)
 *    On multiplexing-only qcom-soc modems, MaxActiveBearers=0 while
 *    MaxActiveMultiplexedBearers=254; sleep-sync calls count_bearers(CONNECTED)
 *    without FLAG_MULTIPLEXED, tripping 0 >= 1 and aborting ModemManager.
 *    Clamp the non-multiplexed count at return offset 0x0dee44.
 *
 * Offsets match openSUSE Tumbleweed ModemManager 1.24.2-3.1.aarch64
 * (BuildID ade5e551a67ac231b5424c8e1b30880416150ff8).
 */

#define _GNU_SOURCE
#include <dlfcn.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define MM_GHASH_REMOVE_RET_OFF_1  0x178918UL
#define MM_GHASH_REMOVE_RET_OFF_2  0x1789acUL
#define MM_COUNT_BEARERS_RET_OFF   0x0dee44UL

typedef int         gboolean;
typedef unsigned int guint;
typedef uint32_t    guint32;
typedef void       *gpointer;
typedef const void *gconstpointer;
typedef struct _GHashTable GHashTable;
typedef struct _GList      GList;
typedef void      (*GFunc)       (gpointer data, gpointer user_data);
typedef gboolean  (*GSourceFunc) (gpointer user_data);

#ifndef FALSE
#define FALSE 0
#endif
#ifndef TRUE
#define TRUE 1
#endif
#define G_SOURCE_REMOVE FALSE

typedef gboolean     (*GHashTableRemoveFunc) (GHashTable *, gconstpointer);
typedef GHashTable * (*GHashTableRefFunc)    (GHashTable *);
typedef void         (*GHashTableUnrefFunc)  (GHashTable *);
typedef guint        (*GIdleAddFunc)         (GSourceFunc, gpointer);
typedef void         (*GListForeachFunc)     (GList *, GFunc, gpointer);

typedef struct {
    GHashTable *table;
    gconstpointer key;
} DeferredRemove;

static GHashTableRemoveFunc real_g_hash_table_remove;
static GHashTableRefFunc    real_g_hash_table_ref;
static GHashTableUnrefFunc  real_g_hash_table_unref;
static GIdleAddFunc         real_g_idle_add;
static GListForeachFunc     real_g_list_foreach;
static guint deferred_count;

static void
resolve_syms (void)
{
    if (!real_g_hash_table_remove)
        real_g_hash_table_remove = (GHashTableRemoveFunc) dlsym (RTLD_NEXT, "g_hash_table_remove");
    if (!real_g_hash_table_ref)
        real_g_hash_table_ref = (GHashTableRefFunc) dlsym (RTLD_NEXT, "g_hash_table_ref");
    if (!real_g_hash_table_unref)
        real_g_hash_table_unref = (GHashTableUnrefFunc) dlsym (RTLD_NEXT, "g_hash_table_unref");
    if (!real_g_idle_add)
        real_g_idle_add = (GIdleAddFunc) dlsym (RTLD_NEXT, "g_idle_add");
    if (!real_g_list_foreach)
        real_g_list_foreach = (GListForeachFunc) dlsym (RTLD_NEXT, "g_list_foreach");
}

__attribute__ ((constructor))
static void
mm_netlink_fix_init (void)
{
    resolve_syms ();
    fprintf (stderr, "[libmm-netlink-fix] initialized (real=%p, foreach=%p)\n",
             (void *) real_g_hash_table_remove, (void *) real_g_list_foreach);
}

static gboolean
mm_caller_offset (void *ret, uintptr_t *out_off)
{
    Dl_info info;

    if (!ret || dladdr (ret, &info) == 0 || !info.dli_fbase || !info.dli_fname)
        return FALSE;

    if (strstr (info.dli_fname, "ModemManager") == NULL)
        return FALSE;

    *out_off = (uintptr_t) ret - (uintptr_t) info.dli_fbase;
    return TRUE;
}

static gboolean
deferred_remove_cb (gpointer user_data)
{
    DeferredRemove *d = user_data;

    real_g_hash_table_remove (d->table, d->key);
    real_g_hash_table_unref (d->table);
    free (d);
    return G_SOURCE_REMOVE;
}

gboolean
g_hash_table_remove (GHashTable *hash_table, gconstpointer key)
{
    void *ret = __builtin_return_address (0);
    uintptr_t off = 0;

    resolve_syms ();

    if (mm_caller_offset (ret, &off)) {
        if (getenv ("MM_NETLINK_FIX_DEBUG"))
            fprintf (stderr, "[libmm-netlink-fix] remove call from ModemManager off=0x%lx\n",
                     (unsigned long) off);

        if ((off == MM_GHASH_REMOVE_RET_OFF_1 ||
             off == MM_GHASH_REMOVE_RET_OFF_2) &&
            real_g_hash_table_ref && real_g_hash_table_unref && real_g_idle_add) {
            DeferredRemove *d = calloc (1, sizeof (*d));

            if (d) {
                d->table = real_g_hash_table_ref (hash_table);
                d->key = key;
                real_g_idle_add (deferred_remove_cb, d);

                if (deferred_count++ < 20)
                    fprintf (stderr, "[libmm-netlink-fix] deferred transaction removal (total=%u)\n",
                             deferred_count);
                return TRUE;
            }
        }
    }

    return real_g_hash_table_remove (hash_table, key);
}

void
g_list_foreach (GList *list, GFunc func, gpointer user_data)
{
    void *ret = __builtin_return_address (0);
    uintptr_t off = 0;

    resolve_syms ();
    real_g_list_foreach (list, func, user_data);

    if (user_data && mm_caller_offset (ret, &off) && off == MM_COUNT_BEARERS_RET_OFF) {
        guint32 *ctx = (guint32 *) user_data;
        if ((ctx[0] & 0x4U) == 0 && ctx[1] > 0) {
            fprintf (stderr,
                     "[libmm-netlink-fix] clamping count_bearers(flags=0x%x) %u -> 0\n",
                     ctx[0], ctx[1]);
            ctx[1] = 0;
        }
    }
}
