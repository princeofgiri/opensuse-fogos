/*
 * libmm-netlink-fix: work around ModemManager 1.24.2 use-after-free in
 * mm-netlink.c transaction_complete().
 *
 * Upstream commit 9317cbc4 ("netlink: fix use-after-free calling
 * completion_fn on transaction completion") caches tr->completion_fn before
 * g_hash_table_remove() frees the transaction.  The released 1.24.2 binary
 * instead loads completion_fn from the freed Transaction after removal:
 *
 *   178904: str  xzr, [x19, #0x18]  ; steal completion_task
 *   178908: ldr  x0, [x19]          ; tr->self
 *   17890c: ldr  w24, [sp, #0x58]   ; saved_errno
 *   178910: ldr  x0, [x0, #0x30]    ; self->transactions
 *   178914: bl   g_hash_table_remove
 *   178918: cbz  w24, 0x1789ac      ; saved_errno == 0 -> read completion_fn
 *   ...
 *   1789a0: ldr  w1, [x19, #0x8]    ; sequence_id
 *   1789a4: ldr  x0, [x0, #0x30]    ; self->transactions
 *   1789a8: bl   g_hash_table_remove
 *   1789ac: ldr  x3, [x19, #0x20]   ; tr->completion_fn  <-- use after free
 *   1789c0: blr  x3
 *
 * Transaction layout (1.24.2):
 *   0x00 MMNetlink *self
 *   0x08 guint32    sequence_id
 *   0x10 GSource   *timeout_source
 *   0x18 GTask     *completion_task
 *   0x20 MsgFunc    completion_fn
 *
 * Instead of trying to repair the freed object (writing to freed memory can
 * corrupt the allocator), we defer the actual hash table removal to an idle
 * callback on the same main context.  transaction_complete() then reads a
 * still-live Transaction; the normal GDestroyNotify (transaction_free) runs
 * one main loop iteration later, exactly as it would have.
 *
 * The call sites are matched by their return address inside the main
 * executable, so only the two affected calls are deferred.  The offsets
 * below are for the openSUSE Tumbleweed ModemManager 1.24.2-3.1.aarch64
 * build (BuildID ade5e551a67ac231b5424c8e1b30880416150ff8).  Remove this
 * shim once ModemManager includes upstream commit 9317cbc4.
 */

#define _GNU_SOURCE
#include <dlfcn.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include <glib.h>

#define MM_GHASH_REMOVE_RET_OFF_1 0x178918UL
#define MM_GHASH_REMOVE_RET_OFF_2 0x1789acUL

typedef gboolean (*GHashTableRemoveFunc) (GHashTable *, gconstpointer);

typedef struct {
    GHashTable *table;
    gconstpointer key;
} DeferredRemove;

static GHashTableRemoveFunc real_g_hash_table_remove;
static guint deferred_count;

__attribute__ ((constructor))
static void
mm_netlink_fix_init (void)
{
    real_g_hash_table_remove = (GHashTableRemoveFunc) dlsym (RTLD_NEXT, "g_hash_table_remove");
    fprintf (stderr, "[libmm-netlink-fix] initialized (real=%p)\n",
             (void *) real_g_hash_table_remove);
}

static gboolean
deferred_remove_cb (gpointer user_data)
{
    DeferredRemove *d = user_data;

    real_g_hash_table_remove (d->table, d->key);
    g_hash_table_unref (d->table);
    g_free (d);
    return G_SOURCE_REMOVE;
}

gboolean
g_hash_table_remove (GHashTable *hash_table, gconstpointer key)
{
    void *ret = __builtin_return_address (0);

    if (!real_g_hash_table_remove)
        real_g_hash_table_remove = (GHashTableRemoveFunc) dlsym (RTLD_NEXT, "g_hash_table_remove");

    if (ret) {
        Dl_info info;

        if (dladdr (ret, &info) != 0 && info.dli_fbase && info.dli_fname) {
            uintptr_t off = (uintptr_t) ret - (uintptr_t) info.dli_fbase;

            if (getenv ("MM_NETLINK_FIX_DEBUG"))
                fprintf (stderr, "[libmm-netlink-fix] remove call from %s off=0x%lx\n",
                         info.dli_fname, (unsigned long) off);

            if (strstr (info.dli_fname, "ModemManager") != NULL &&
                (off == MM_GHASH_REMOVE_RET_OFF_1 ||
                 off == MM_GHASH_REMOVE_RET_OFF_2)) {
                DeferredRemove *d = g_new (DeferredRemove, 1);

                d->table = g_hash_table_ref (hash_table);
                d->key = key;
                g_idle_add (deferred_remove_cb, d);

                if (deferred_count++ < 20)
                    fprintf (stderr, "[libmm-netlink-fix] deferred transaction removal (total=%u)\n",
                             deferred_count);
                return TRUE;
            }
        }
    }

    return real_g_hash_table_remove (hash_table, key);
}
