/* Mail.MailSession — message listing, local and Camel search, body text index. */

public partial class Mail.MailSession {
    public async GenericArray<Message> list_messages (
        Account account,
        Folder folder,
        bool refresh,
        Cancellable? cancellable = null,
        bool watch = false,
        GenericArray<Message>? previous = null,
        bool high = false,
        uint refresh_timeout_seconds = 0
    ) throws Error {
        if (cancellable != null && cancellable.is_cancelled ())
            throw new IOError.CANCELLED ("Cancelled");
        if (folder.is_virtual_view)
            return new GenericArray<Message> ();

        var camel_folder = yield open_camel_folder (account, folder, null);
        if (watch)
            watch_camel_folder (account, folder, camel_folder);

        this._last_list_refresh_failed = false;
        this._last_list_refresh_rewound = false;
        this._last_list_refresh_completed = false;
        this._last_list_refresh_authoritative = false;
        var refresh_completed = true;
        var refresh_performed = false;
        /* Camel UID count before Graph/IMAP refresh_info — used so a “finished”
         * walk on a still-tiny local summary cannot wipe Letter’s longer index. */
        uint camel_uids_before = 0;
        if (refresh
            && refresh_timeout_seconds != REFRESH_INFO_SKIP
            && !folder_has_pending_flags (account, folder)) {
            camel_uids_before = folder_list_uids (camel_folder).length;
            refresh_performed = true;
            refresh_completed = yield refresh_folder_info (
                camel_folder,
                high,
                cancellable,
                refresh_timeout_seconds
            );
        }
        this._last_list_refresh_incomplete = refresh && !refresh_completed;
        /* Pending flags and REFRESH_INFO_SKIP leave refresh_completed true
         * without talking to the server. That must not count as finished. */
        var server_refresh_finished = refresh_performed
            && refresh_completed
            && !this.last_list_refresh_failed;
        this._last_list_refresh_completed = server_refresh_finished;
        var letter_n = previous != null ? previous.length : 0;
        this._last_list_refresh_authoritative = server_refresh_finished
            && HeaderListPolicy.camel_summary_caught_up (letter_n, camel_uids_before);

        if (cancellable != null && cancellable.is_cancelled ())
            throw new IOError.CANCELLED ("Cancelled");

        GenericArray<Message>? messages = null;
        var merged = false;
        uint added = 0;
        uint gone = 0;
        if (refresh && previous != null && previous.length > 0)
            messages = merge_folder_messages (account, camel_folder, folder, previous, out added, out gone);
        if (messages == null) {
            if (refresh && previous != null && previous.length > 0) {
                Utils.sync_log_detail (
                    "headers “%s” delta too large (+%u -%u) — full collect (had %u)".printf (
                        folder.name,
                        added,
                        gone,
                        previous.length
                    )
                );
            }
            messages = yield collect_messages (account, camel_folder, folder, cancellable);
        } else {
            merged = true;
        }

        /* Header shrink policy (objective, not folder kind/name):
         *
         * Catastrophic = incoming + INCOMPLETE_REFRESH_SHRINK_MAX < previous.
         *
         * 1. Incomplete refresh (budget timed out) → keep prior list.
         * 2. Finished refresh + Camel already caught up with Letter → accept
         *    the shorter list (other clients / Empty Trash). If Camel started
         *    far behind Letter, “finished” is untrusted — keep prior.
         * 3. Gmail Important logs as “complete Important” (same Camel guard).
         * 4. Local-only / SKIP / pending-flags on a large folder → keep prior.
         * 5. Small folders + complete refresh → trust.
         *
         * Empty Trash/Junk *from Letter* clears RAM/disk/high-water first, so
         * previous is already empty before the next list_messages. */
        if (previous != null
            && previous.length > 0
            && messages.length + INCOMPLETE_REFRESH_SHRINK_MAX < previous.length) {
            string reason;
            var keep = HeaderListPolicy.keep_prior_on_shrink (
                account.kind,
                folder.kind,
                previous.length,
                messages.length,
                refresh,
                refresh_completed,
                server_refresh_finished,
                camel_uids_before,
                out reason
            );

            if (keep) {
                var kept = previous.length;
                var partial = messages.length;
                messages = merge_incomplete_refresh_keep (previous, messages);
                sort_messages_by_date (messages);
                Utils.sync_log_detail (
                    "headers “%s” %s — keep %u (reject shrink to %u, +%u tip, Camel had %u)".printf (
                        folder.name,
                        reason,
                        kept,
                        partial,
                        messages.length > kept ? messages.length - kept : 0,
                        camel_uids_before
                    )
                );
                merged = true;
                added = messages.length > kept ? messages.length - kept : 0;
                gone = 0;
                /* A finished refresh stays finished. Keeping Letter's longer
                 * list must not pin the startup cursor on this folder, or
                 * Inbox is skipped on every later launch. */
                if (!refresh_completed)
                    this._last_list_refresh_incomplete = true;
            } else if (reason == "complete empty"
                || reason == "small-folder trust shrink"
                || reason == "complete Important"
                || reason == "complete server list") {
                Utils.sync_log_detail (
                    "headers “%s” %s (%u ← %u, Camel had %u)".printf (
                        folder.name,
                        reason,
                        messages.length,
                        previous.length,
                        camel_uids_before
                    )
                );
            }
        }

        if (refresh) {
            if (merged && added == 0 && gone == 0) {
                Utils.sync_log_detail ("headers “%s” unchanged (%u messages)".printf (
                    folder.name,
                    messages.length
                ));
            } else if (merged) {
                Utils.sync_log_detail ("headers “%s” delta-merge +%u -%u → %u messages".printf (
                    folder.name,
                    added,
                    gone,
                    messages.length
                ));
            } else {
                Utils.sync_log_detail ("headers “%s” full-collect (%u messages)".printf (
                    folder.name,
                    messages.length
                ));
            }
        } else if (messages.length >= 500) {
            Utils.sync_log_detail ("headers “%s” local-summary (%u messages)".printf (
                folder.name,
                messages.length
            ));
        }

        apply_counts_from_messages (folder, messages);
        messages = retain_local_only (messages, previous);
        Conversation.prune_duplicate_sends (messages);
        messages = without_retired_moves (account, folder, messages);
        apply_counts_from_messages (folder, messages);
        return messages;
    }

    /* Keep every prior header; append UIDs present only in the partial list. */
    private static GenericArray<Message> merge_incomplete_refresh_keep (
        GenericArray<Message> previous,
        GenericArray<Message> partial
    ) {
        var have = new HashTable<string, uint8> (str_hash, str_equal);
        var result = new GenericArray<Message> ();
        for (uint i = 0; i < previous.length; i++) {
            result.add (previous[i]);
            if (previous[i].uid != null && previous[i].uid.length > 0)
                have.set (previous[i].uid, 1);
        }
        for (uint i = 0; i < partial.length; i++) {
            var uid = partial[i].uid;
            if (uid == null || uid.length == 0 || have.contains (uid))
                continue;
            have.set (uid, 1);
            result.add (partial[i]);
        }
        return result;
    }

    private static void sort_messages_by_date (GenericArray<Message> messages) {
        messages.sort ((a, b) => {
            if (a.date < b.date)
                return 1;
            if (a.date > b.date)
                return -1;
            return 0;
        });
    }

    public async void follow_folder (Account account, Folder folder) throws Error {
        if (folder.is_virtual_view)
            return;
        var camel_folder = yield open_camel_folder (account, folder, null);
        watch_camel_folder (account, folder, camel_folder);
    }

    /* Local Camel FolderSearch. Body matches use FolderSearch with
     * only_cached_messages — Folder.search_by_expression leaves that false, so
     * body-contains calls get_message_sync per UID and SIGSEGVs on EWS/M365. */
    public async GenericArray<Message> search_folder_local (
        Account account,
        Folder folder,
        SearchQuery query,
        bool include_body = true,
        uint limit = 400
    ) throws Error {
        var messages = new GenericArray<Message> ();
        if (query.is_empty || limit == 0)
            return messages;

        var camel_folder = yield open_camel_folder (account, folder, null);
        /* Never call Camel.Folder.has_search_capability: the VAPI marks it
         * [NoWrapper], so Vala calls the class slot directly and Camel 3.56
         * leaves that slot NULL — the call jumps to address 0. The Camel search
         * entry points guard their own vfuncs and return NULL when missing. */

        var outgoing = folder.kind == FolderKind.SENT
            || folder.kind == FolderKind.DRAFTS
            || folder.kind == FolderKind.OUTBOX;
        /* The body pass runs the whole query, not just the text clauses: a
         * from:/to: filter has to constrain body hits the same way it
         * constrains header hits. Without a text clause there is nothing a body
         * could add over Letter's own header scan. */
        if (include_body && !query_has_text_clause (query))
            return messages;

        GenericArray<string> uids;
        if (include_body) {
            uids = yield search_body_index (account, folder, query, limit);
        } else {
            yield enter_camel (false);
            try {
                uids = folder_search_uids (
                    camel_folder,
                    header_search_expression (query, false)
                );
            } catch (Error e) {
                Utils.sync_log ("camel search “%s” error: %s".printf (folder.name, e.message));
                uids = new GenericArray<string> ();
            } finally {
                leave_camel (false);
            }
        }

        Idle.add (search_folder_local.callback);
        yield;

        for (uint i = 0; i < uids.length && messages.length < limit; i++) {
            var uid = uids[i];
            var info = camel_folder.get_message_info (uid);
            if (info == null)
                continue;
            var message = message_from_info (account, uid, info, folder, outgoing);
            if (include_body && !SearchQuery.matches_header_filters (message, query))
                continue;
            messages.add (message);

            if (i % 64 == 63) {
                Idle.add (search_folder_local.callback);
                yield;
            }
        }
        return messages;
    }

    public async GenericArray<string> search_folder_expression_uids (
        Account account,
        Folder folder,
        SearchQuery query,
        bool include_body = false
    ) throws Error {
        var uids = new GenericArray<string> ();
        if (query.is_empty)
            return uids;

        var camel_folder = yield open_camel_folder (account, folder, null);

        if (include_body && !query_has_text_clause (query))
            return uids;

        if (include_body)
            return yield search_body_index (account, folder, query, 400);

        yield enter_camel (false);
        try {
            uids = folder_search_uids (
                camel_folder,
                header_search_expression (query, false)
            );
        } catch (Error e) {
            debug ("Indexed search %s: %s", folder.name, e.message);
            uids = new GenericArray<string> ();
        } finally {
            leave_camel (false);
        }
        return uids;
    }

    public async GenericArray<Message> search_folder (
        Account account,
        Folder folder,
        SearchQuery query
    ) throws Error {
        return yield search_folder_local (account, folder, query, false, 400);
    }

    /* Only a contains:/bare term can match a body; from: and to: are headers. */
    private static bool query_has_text_clause (SearchQuery query) {
        for (uint i = 0; i < query.clauses.length; i++) {
            var clause = query.clauses[i];
            if (clause.kind == SearchFilterKind.TEXT && clause.folded.length > 0)
                return true;
        }
        return false;
    }

    public static string header_search_expression (SearchQuery query, bool include_body = false) {
        if (query.is_empty)
            return "(match-all false)";

        if (query.clauses.length == 1)
            return "(match-all %s)".printf (search_clause_sexp (query.clauses[0], include_body));

        var parts = new string[query.clauses.length];
        for (uint i = 0; i < query.clauses.length; i++)
            parts[i] = search_clause_sexp (query.clauses[i], include_body);
        return "(match-all (and %s))".printf (string.joinv (" ", parts));
    }

    private static string search_clause_sexp (SearchClause clause, bool include_body) {
        var encoded = new StringBuilder ();
        Camel.SExp.encode_string (encoded, clause.folded);
        var value = encoded.str;
        switch (clause.kind) {
            case SearchFilterKind.FROM:
                return "(header-contains \"From\" %s)".printf (value);
            case SearchFilterKind.TO:
                return "(or (header-contains \"To\" %s) (header-contains \"Cc\" %s))".printf (value, value);
            default:
                var words = SearchQuery.folded_words (clause.folded);
                if (words.length <= 1)
                    return search_token_clause (clause.folded, include_body);
                var parts = new string[words.length];
                for (uint i = 0; i < words.length; i++)
                    parts[i] = search_token_clause (words[i], include_body);
                return "(and %s)".printf (string.joinv (" ", parts));
        }
    }

    private static string search_token_clause (string token, bool include_body = false) {
        var encoded = new StringBuilder ();
        Camel.SExp.encode_string (encoded, token);
        var value = encoded.str;
        if (include_body) {
            return "(or (header-contains \"Subject\" %s) (header-contains \"From\" %s) (header-contains \"To\" %s) (header-contains \"Cc\" %s) (body-contains %s))".printf (
                value,
                value,
                value,
                value,
                value
            );
        }

        return "(or (header-contains \"Subject\" %s) (header-contains \"From\" %s) (header-contains \"To\" %s) (header-contains \"Cc\" %s))".printf (
            value,
            value,
            value,
            value
        );
    }

    /* Camel 3.58+: dup_uids / search_sync / weak transferred UIDs.
     * Camel ≤3.56: get_uids+free_uids / search_by_expression+search_free / owned UIDs. */
    private static GenericArray<string> folder_list_uids (Camel.Folder camel_folder) {
        var uids = new GenericArray<string> ();
#if HAVE_CAMEL_3_58
        var raw = camel_folder.dup_uids ();
        for (uint i = 0; i < raw.length; i++)
            uids.add (raw[i]);
#else
        unowned GenericArray<string> raw = camel_folder.get_uids ();
        for (uint i = 0; i < raw.length; i++)
            uids.add (raw[i]);
        camel_folder.free_uids (raw);
#endif
        return uids;
    }

    /* camel_folder_search_free takes the array over (g_ptr_array_free). The
     * 3.56 VAPI returns it owned, so Vala would unref it too — that double
     * free corrupts the heap. Camel 3.58 search_sync transfers a weak array
     * and has no FolderSearch type. */
#if !HAVE_CAMEL_3_58
    [CCode (cname = "camel_folder_search_free")]
    private static extern void camel_search_free_owned (
        Camel.Folder folder,
        owned GenericArray<string> result
    );

#endif

    /* Header search only — summary fields, never a MIME fetch. */
    private static GenericArray<string> folder_search_uids (
        Camel.Folder camel_folder,
        string expression
    ) throws Error {
#if HAVE_CAMEL_3_58
        GenericArray<weak string>? found = null;
        camel_folder.search_sync (expression, out found, null);
        var uids = new GenericArray<string> ();
        if (found == null)
            return uids;
        for (uint i = 0; i < found.length; i++)
            uids.add (found[i]);
        return uids;
#else
        var found = camel_folder.search_by_expression (expression, null);
        var uids = new GenericArray<string> ();
        if (found == null)
            return uids;
        for (uint i = 0; i < found.length; i++)
            uids.add (found[i]);
        camel_search_free_owned (camel_folder, (owned) found);
        return uids;
#endif
    }

    /* Folded plain text already extracted during prefetch / open. No MIME
     * parse and no Camel FolderSearch at query time. Yields so Enter search
     * does not freeze the list while scanning large body indexes. */
    private async GenericArray<string> search_body_index (
        Account account,
        Folder folder,
        SearchQuery query,
        uint limit
    ) {
        var uids = new GenericArray<string> ();
        var tokens = query.text_tokens ();
        if (tokens.length == 0)
            return uids;

        var t0 = Utils.sync_tick ();
        uint scanned = 0;
        yield BodyTextIndex.scan_async (
            account.source_uid ?? account.uid,
            folder.full_name,
            (uid, text) => {
                scanned++;
                if (query.match_any) {
                    var any = false;
                    for (uint i = 0; i < tokens.length; i++) {
                        if (text.contains (tokens[i])) {
                            any = true;
                            break;
                        }
                    }
                    if (!any)
                        return true;
                } else {
                    for (uint i = 0; i < tokens.length; i++) {
                        if (!text.contains (tokens[i]))
                            return true;
                    }
                }
                uids.add (uid);
                return uids.length < limit;
            }
        );

        if (scanned > 0) {
            Utils.sync_log (
                "body index search “%s” %s → %u of %u indexed".printf (
                    folder.name,
                    Utils.sync_ms (t0),
                    uids.length,
                    scanned
                )
            );
        }
        return uids;
    }

    public void index_cached_body (Account account, Folder folder, string uid, string? plain_text) {
        this.body_text_index.add (
            account.source_uid ?? account.uid,
            folder.full_name,
            uid,
            plain_text
        );
    }

    /* Index MIME already on disk that is not yet in BodyTextIndex (beyond tip
     * prefetch). Offline only — never Graph. Returns how many were newly indexed. */
    public async uint index_more_cached_bodies (
        Account account,
        Folder folder,
        uint max_new = 500,
        Cancellable? cancellable = null
    ) throws Error {
        if (max_new == 0 || folder.is_virtual_view)
            return 0;

        var camel_folder = yield open_camel_folder (account, folder, cancellable);
        var account_uid = account.source_uid ?? account.uid;
        var all = folder_list_uids (camel_folder);
        uint added = 0;
        for (uint i = 0; i < all.length && added < max_new; i++) {
            if (cancellable != null && cancellable.is_cancelled ())
                break;
            var uid = all[i];
            if (this.body_text_index.has (account_uid, folder.full_name, uid))
                continue;
            if (!message_body_file_exists (camel_folder, uid))
                continue;
            index_disk_body_if_needed (account, folder, camel_folder, uid);
            if (this.body_text_index.has (account_uid, folder.full_name, uid))
                added++;
            if (added % 8 == 0 || i % 64 == 63) {
                Idle.add (index_more_cached_bodies.callback);
                yield;
            }
        }
        if (added > 0) {
            Utils.sync_log (
                "body index deepen “%s” +%u (of %u camel uids)".printf (
                    folder.name,
                    added,
                    all.length
                )
            );
            release_transient_memory ();
        }
        return added;
    }
}
