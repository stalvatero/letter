/* Disk paths, tuning constants and message-id helpers shared by Letter's
 * mail engines (formerly statics of the Camel MailSession). */
public class Mail.MailCache : Object {
    public static string prefetch_cursor_cache_dir () {
        return Path.build_filename (Environment.get_user_cache_dir (), "letter", "prefetch-cursors");
    }

    public static string prefetch_cursor_cache_file () {
        return Path.build_filename (prefetch_cursor_cache_dir (), "cursors");
    }

    /* Matches camel_search_util_hash_message_id / FolderSearch.util_hash_message_id
     * (first 8 bytes of MD5), so conversation threading stays compatible. */
    private static uint64 hash_message_id (string message_id, bool needs_decode) {
        string text = message_id;
        if (needs_decode) {
            var decoded = Camel.header_msgid_decode (message_id);
            if (decoded != null && decoded.length > 0)
                text = decoded;
        }
        return hash_message_id_raw (text);
    }

    public static uint64[] msgid_refs_from_raw_headers (string? in_reply_to, string? references) {
        return hashes_from_id_headers (in_reply_to, references);
    }

    /* Parent Message-ID plus every ancestor already known. A local sent copy
     * often has no raw Message-ID until the folder is aligned; the hash chain
     * is what keeps the next reply or forward in the conversation. */
    public static uint64[] thread_refs_for_reply (MessageContent? reply_of) {
        if (reply_of == null)
            return {};
        var seen = new HashTable<string, uint8> (str_hash, str_equal);
        var list = new Array<uint64> ();
        if (reply_of.ancestor_refs != null) {
            for (uint i = 0; i < reply_of.ancestor_refs.length; i++)
                append_msgid_ref (list, seen, reply_of.ancestor_refs[i]);
        }
        var header = msgid_refs_from_raw_headers (reply_of.in_reply_to, reply_of.references);
        for (uint i = 0; i < header.length; i++)
            append_msgid_ref (list, seen, header[i]);
        append_msgid_ref (list, seen, hash_message_id_raw (reply_of.message_id));
        return msgid_ref_list_copy (list);
    }

    public static uint64[] union_msgid_refs (uint64[]? a, uint64[]? b) {
        var seen = new HashTable<string, uint8> (str_hash, str_equal);
        var list = new Array<uint64> ();
        if (a != null) {
            for (uint i = 0; i < a.length; i++)
                append_msgid_ref (list, seen, a[i]);
        }
        if (b != null) {
            for (uint i = 0; i < b.length; i++)
                append_msgid_ref (list, seen, b[i]);
        }
        return msgid_ref_list_copy (list);
    }

    public static void apply_reply_thread (Message message, MessageContent? reply_of) {
        if (reply_of == null)
            return;
        var refs = thread_refs_for_reply (reply_of);
        if (refs.length > 0)
            message.msgid_refs = union_msgid_refs (message.msgid_refs, refs);
        if (message.conversation_key == null || message.conversation_key.length == 0) {
            var key = conversation_key_from_raw_headers (
                reply_of.conversation_id, null, reply_of.thread_index
            );
            if (key != null && key.length > 0)
                message.conversation_key = key;
        }
    }

    private static void append_msgid_ref (
        Array<uint64> list,
        HashTable<string, uint8> seen,
        uint64 hash
    ) {
        if (hash == 0)
            return;
        var key = hash.to_string ();
        if (seen.contains (key))
            return;
        seen.set (key, 1);
        list.append_val (hash);
    }

    private static uint64[] msgid_ref_list_copy (Array<uint64> list) {
        if (list.length == 0)
            return {};
        var copy = new uint64[list.length];
        for (uint i = 0; i < list.length; i++)
            copy[i] = list.index (i);
        return copy;
    }

    public static string? conversation_key_from_raw_headers (
        string? conversation_id,
        string? gm_thrid,
        string? thread_index
    ) {
        return conversation_key_from_headers (conversation_id, gm_thrid, thread_index);
    }

    /** Camel-free Message-ID hash for ImapMailBackend (same MD5 truncation). */
    public static uint64 hash_message_id_raw (string? message_id) {
        if (message_id == null)
            return 0;
        var text = message_id.strip ();
        if (text.length == 0)
            return 0;
        var lt = text.index_of_char ('<');
        var gt = text.index_of_char ('>');
        if (lt >= 0 && gt > lt)
            text = text.substring (lt, gt - lt + 1);
        if (text.length == 0)
            return 0;

        var checksum = new Checksum (ChecksumType.MD5);
        checksum.update (text.data, text.length);
        uint8[] digest = new uint8[16];
        size_t digest_len = digest.length;
        checksum.get_digest (digest, ref digest_len);
        uint64 hash = 0;
        Memory.copy (&hash, digest, sizeof (uint64));
        return hash;
    }

    public static bool folder_is_heavy (Folder folder) {
        /* Role in the mailbox tree (IMAP/Graph special use), NOT size.
         * Size-based behaviour uses HEADER_LIST_LARGE / folder_is_large. */
        return folder.is_archive_mailbox
            || folder.kind == FolderKind.JUNK
            || folder.kind == FolderKind.TRASH;
    }

    /* 0 → default (HIGH 45s / LOW 90s). REFRESH_INFO_SKIP → merge Camel only. */
    public const uint REFRESH_INFO_SKIP = uint.MAX;

    public const uint REFRESH_INFO_BRIEF = 15;

    /* User Update Folder: same as FORCE but refresh_folder_info never budget-cancels. */
    public const uint REFRESH_INFO_FORCE_UNTIL_DONE = uint.MAX - 1;

    /* Folders with at least this many known headers are treated as *large*
     * for list UX and shrink protection — objective scale, not folder kind
     * or display name (custom archive, big Sent, big Trash, …). */
    public const uint HEADER_LIST_LARGE = HeaderListPolicy.LARGE;

    private static void append_msgid_hash (
        Array<uint64> list,
        HashTable<string, uint8> seen,
        uint64 hash
    ) {
        if (hash == 0)
            return;
        var key = hash.to_string ();
        if (seen.contains (key))
            return;
        seen.set (key, 1);
        list.append_val (hash);
    }

    private static string? conversation_key_from_headers (
        string? conversation_id,
        string? gm_thrid,
        string? thread_index
    ) {
        var cid = unfold_header (conversation_id);
        if (cid.length > 0)
            return "cid:%s".printf (cid.casefold ());

        var gm = unfold_header (gm_thrid);
        if (gm.length > 0)
            return "gm:%s".printf (gm);

        var root = thread_index_root (thread_index);
        if (root != null)
            return "ti:%s".printf (root);
        return null;
    }

    private static string? thread_index_root (string? raw) {
        var compact = compact_header (raw);
        if (compact.length == 0)
            return null;

        uint8[] decoded = Base64.decode (compact);
        if (decoded.length < 22)
            return null;

        var root = new uint8[22];
        for (int i = 0; i < 22; i++)
            root[i] = decoded[i];
        return Base64.encode (root);
    }

    private static uint64[] hashes_from_id_headers (string? in_reply_to, string? references) {
        var seen = new HashTable<string, uint8> (str_hash, str_equal);
        var list = new Array<uint64> ();
        collect_msgid_hashes (list, seen, in_reply_to);
        collect_msgid_hashes (list, seen, references);
        if (list.length == 0)
            return {};

        var copy = new uint64[list.length];
        for (uint i = 0; i < list.length; i++)
            copy[i] = list.index (i);
        return copy;
    }

    private static void collect_msgid_hashes (
        Array<uint64> list,
        HashTable<string, uint8> seen,
        string? raw
    ) {
        if (raw == null || raw.length == 0)
            return;

        var text = decode_identity_header (raw);
        if (text.length == 0)
            return;

        int i = 0;
        bool found = false;
        while (i < text.length) {
            var start = text.index_of_char ('<', i);
            if (start < 0)
                break;
            var end = text.index_of_char ('>', start + 1);
            if (end < 0)
                break;
            found = true;
            add_msgid_hash (list, seen, text.substring (start, end - start + 1));
            i = end + 1;
        }
        if (!found)
            add_msgid_hash (list, seen, text);
    }

    private static string decode_identity_header (string raw) {
        // Decode RFC 2047 encoded-words first so =3C...=3E become <...>.
        var decoded = Camel.header_decode_string (raw, "UTF-8");
        if (decoded != null && decoded.length > 0)
            return unfold_header (decoded);
        return unfold_header (raw);
    }

    private static void add_msgid_hash (
        Array<uint64> list,
        HashTable<string, uint8> seen,
        string raw
    ) {
        var id = unfold_header (raw);
        if (id.length == 0)
            return;
        var hash = hash_message_id (id, true);
        append_msgid_hash (list, seen, hash);
    }

    private static string unfold_header (string? raw) {
        if (raw == null || raw.length == 0)
            return "";

        var builder = new StringBuilder ();
        bool space = false;
        for (int i = 0; i < raw.length; i++) {
            var c = raw[i];
            if (c == ' ' || c == '\t' || c == '\r' || c == '\n') {
                space = true;
                continue;
            }
            if (space && builder.len > 0)
                builder.append_c (' ');
            space = false;
            builder.append_c (c);
        }
        return builder.str;
    }

    private static string compact_header (string? raw) {
        if (raw == null)
            return "";

        var builder = new StringBuilder ();
        for (int i = 0; i < raw.length; i++) {
            var c = raw[i];
            if (c != ' ' && c != '\t' && c != '\r' && c != '\n')
                builder.append_c (c);
        }
        return builder.str;
    }

    /* Turn data:image…;base64,… HTML into CID parts.
     * Graph and Gmail drop raw data-URI images, so the recipient sees the
     * <img> tag as text. Callers attach the bytes with a matching Content-ID. */
    public static string extract_inline_data_images (string html, GenericArray<Attachment> inlines) {
        var result = new StringBuilder ();
        int cursor = 0;
        uint serial = 0;
        while (cursor < html.length) {
            var start = html.index_of ("data:image/", cursor);
            if (start < 0) {
                result.append (html.substring (cursor));
                break;
            }

            var quote = '\0';
            if (start > 0 && (html[start - 1] == '"' || html[start - 1] == '\''))
                quote = html[start - 1];

            var meta_end = html.index_of (";base64,", start);
            if (meta_end < 0) {
                result.append (html.substring (cursor, start + 11 - cursor));
                cursor = start + 11;
                continue;
            }

            var mime = html.substring (start + 5, meta_end - (start + 5)).strip ();
            var data_start = meta_end + 8; /* ";base64," */
            int data_end;
            if (quote != '\0') {
                data_end = html.index_of_char (quote, data_start);
                if (data_end < 0)
                    data_end = html.length;
            } else {
                data_end = data_start;
                while (data_end < html.length) {
                    var c = html[data_end];
                    if (c == ' ' || c == '\t' || c == '\n' || c == '\r'
                        || c == '"' || c == '\'' || c == '>' || c == ')')
                        break;
                    data_end++;
                }
            }

            var b64 = html.substring (data_start, data_end - data_start)
                .replace ("\n", "")
                .replace ("\r", "")
                .replace (" ", "");
            var raw = Base64.decode (b64);
            if (raw.length == 0) {
                result.append (html.substring (cursor, data_end - cursor));
                cursor = data_end;
                continue;
            }

            serial++;
            var cid = "letter.%s@letter".printf (Uuid.string_random ());
            var ext = "png";
            var mime_down = mime.down ();
            if (mime_down.has_suffix ("jpeg") || mime_down.has_suffix ("jpg"))
                ext = "jpg";
            else if (mime_down.has_suffix ("gif"))
                ext = "gif";
            else if (mime_down.has_suffix ("webp"))
                ext = "webp";
            inlines.add (new Attachment () {
                filename = "image-%u.%s".printf (serial, ext),
                mime_type = mime,
                data = new Bytes (raw),
                content_id = cid,
                inline_part = true,
            });

            result.append (html.substring (cursor, start - cursor));
            result.append ("cid:");
            result.append (cid);
            /* Leave the closing quote / following HTML for the next copy. */
            cursor = data_end;
        }

        if (inlines.length > 0)
            Utils.sync_log ("outgoing inline images: %u CID part(s)".printf (inlines.length));
        var html_out = result.str;
        if (html_out.contains ("mail-img-selected"))
            html_out = Utils.replace_literal (html_out, " mail-img-selected", "");
        return html_out;
    }

    public static string unique_child_path (string? parent_full, string leaf, GenericArray<Folder> folders) {
        var dest = parent_full != null && parent_full.length > 0
            ? "%s/%s".printf (parent_full, leaf)
            : leaf;
        if (!contains_full_name (folders, dest))
            return dest;

        for (int n = 2; n < 100; n++) {
            var candidate = parent_full != null && parent_full.length > 0
                ? "%s/%s-%d".printf (parent_full, leaf, n)
                : "%s-%d".printf (leaf, n);
            if (!contains_full_name (folders, candidate))
                return candidate;
        }
        return dest;
    }

    private static bool contains_full_name (GenericArray<Folder> folders, string full_name) {
        for (uint i = 0; i < folders.length; i++) {
            if (folders[i].full_name == full_name)
                return true;
        }
        return false;
    }

    public static bool error_text_means_missing (string? text) {
        if (text == null || text.length == 0)
            return false;
        var down = text.down ();
        return down.contains ("erroritemnotfound")
            || down.contains ("not found in the store")
            || down.contains ("specified object was not found")
            || down.contains ("failed to get the correct properties");
    }

    public static string mail_data_root () {
        return Path.build_filename (Environment.get_user_data_dir (), "letter", "mail");
    }

    public static string mail_cache_root () {
        return Path.build_filename (Environment.get_user_cache_dir (), "letter", "mail");
    }

    public static uint64 account_storage_bytes (Account account) {
        var uid = account.source_uid;
        if (uid == null || uid.length == 0)
            return 0;

        if (Account.is_letter_engine_backend (account.backend_name))
            return IdentityCatalog.local_library_bytes (uid);

        return directory_size (Path.build_filename (mail_cache_root (), uid))
            + directory_size (Path.build_filename (mail_data_root (), uid));
    }

    public static uint64 total_storage_bytes (AccountStore store) {
        uint64 total = 0;
        for (uint i = 0; i < store.items.get_n_items (); i++) {
            var account = store.items.get_item (i) as Account;
            if (account == null || account.kind == AccountKind.LOCAL)
                continue;
            total += account_storage_bytes (account);
        }
        return total;
    }

    public static string folder_tree_cache_dir () {
        return Path.build_filename (Environment.get_user_cache_dir (), "letter", "folder-trees");
    }

    public static string folder_tree_cache_file (string account_uid) {
        var safe = Checksum.compute_for_string (ChecksumType.SHA256, account_uid);
        return Path.build_filename (folder_tree_cache_dir (), safe);
    }

    public static void delete_folder_tree_cache (string account_uid) {
        try {
            File.new_for_path (folder_tree_cache_file (account_uid)).delete ();
        } catch (Error e) {
            if (!(e is IOError.NOT_FOUND))
                debug ("Could not delete folder tree cache: %s", e.message);
        }
    }

    /* Persisted Letter header lists so Archive/Sent reopen without walking
     * Camel's full UID set (collect_messages) on every cold start. */
    public static string header_list_cache_dir () {
        return Path.build_filename (Environment.get_user_cache_dir (), "letter", "header-lists");
    }

    public static string header_list_cache_file (string account_uid, string folder_full_name) {
        var account_safe = Checksum.compute_for_string (ChecksumType.SHA256, account_uid);
        var folder_safe = Checksum.compute_for_string (ChecksumType.SHA256, folder_full_name);
        return Path.build_filename (header_list_cache_dir (), account_safe, folder_safe);
    }

    public static void delete_header_list_cache (string account_uid) {
        var account_safe = Checksum.compute_for_string (ChecksumType.SHA256, account_uid);
        var root = header_list_cache_dir ();
        var dir_path = Path.build_filename (root, account_safe);
        if (!dir_path.has_prefix (root + Path.DIR_SEPARATOR_S) && dir_path != root)
            return;
        try {
            var file = File.new_for_path (dir_path);
            if (file.query_exists ())
                delete_file_recursive (file);
        } catch (Error e) {
            debug ("Could not delete header list cache: %s", e.message);
        }
    }

    private static uint64 directory_size (string path) {
        var file = File.new_for_path (path);
        if (!file.query_exists ())
            return 0;
        return directory_size_file (file);
    }

    private static uint64 directory_size_file (File dir) {
        uint64 total = 0;
        try {
            var enumerator = dir.enumerate_children (
                FileAttribute.STANDARD_NAME + "," + FileAttribute.STANDARD_TYPE + "," + FileAttribute.STANDARD_SIZE,
                FileQueryInfoFlags.NOFOLLOW_SYMLINKS
            );
            FileInfo? info = null;
            while ((info = enumerator.next_file ()) != null) {
                if (info.get_file_type () == FileType.DIRECTORY)
                    total += directory_size_file (enumerator.get_child (info));
                else
                    total += info.get_size ();
            }
        } catch (Error e) {
            debug ("Could not measure %s: %s", dir.get_path (), e.message);
        }
        return total;
    }

    private static void delete_file_recursive (File file) throws Error {
        if (file.query_file_type (FileQueryInfoFlags.NOFOLLOW_SYMLINKS) == FileType.DIRECTORY) {
            var enumerator = file.enumerate_children (
                FileAttribute.STANDARD_NAME,
                FileQueryInfoFlags.NOFOLLOW_SYMLINKS
            );
            FileInfo? info = null;
            while ((info = enumerator.next_file ()) != null)
                delete_file_recursive (enumerator.get_child (info));
        }
        file.delete ();
    }

    public const uint PREFETCH_NETWORK_CHUNK = 12;

    /* Newest-first tip window for bulk body download; scroll extends. */
    public const uint BODY_PREFETCH_TIP = 1500;

    private class FolderNode {
        public Folder folder;
        public GenericArray<FolderNode> children = new GenericArray<FolderNode> ();
    }

    /**
     * Build the same sidebar tree Camel list_folders produces: nest by `/`,
     * lift Gmail specials to the root, sort by FolderKind.sort_rank, flatten.
     * Used by ImapMailBackend (no Camel FolderInfo).
     */
    public static GenericArray<Folder> folders_from_imap_paths (GenericArray<string> paths) {
        var roots = folder_nodes_from_paths (paths);
        reshape_gmail_tree (roots);
        sort_folder_nodes (roots);
        var folders = new GenericArray<Folder> ();
        flatten_folder_nodes (roots, 0, folders, false, false);
        return folders;
    }

    private static GenericArray<FolderNode> folder_nodes_from_paths (GenericArray<string> paths) {
        var roots = new GenericArray<FolderNode> ();
        var by_full = new HashTable<string, FolderNode> (str_hash, str_equal);

        for (uint i = 0; i < paths.length; i++) {
            var full = paths[i];
            if (full == null || full.length == 0)
                continue;
            ensure_folder_node_path (full, roots, by_full);
        }
        return roots;
    }

    private static FolderNode ensure_folder_node_path (
        string full,
        GenericArray<FolderNode> roots,
        HashTable<string, FolderNode> by_full
    ) {
        var existing = by_full.get (full);
        if (existing != null)
            return existing;

        var slash = full.last_index_of_char ('/');
        FolderNode? parent = null;
        string leaf;
        if (slash < 0) {
            leaf = full;
        } else {
            var parent_path = full.substring (0, slash);
            parent = ensure_folder_node_path (parent_path, roots, by_full);
            leaf = full.substring (slash + 1);
        }

        var node = new FolderNode ();
        node.folder = new Folder () {
            name = leaf,
            full_name = full,
            unread = 0,
            total = 0,
            flags = 0,
            has_children = false,
        };
        apply_folder_display_name (node.folder);
        by_full.set (full, node);

        if (parent != null) {
            parent.folder.has_children = true;
            parent.children.add (node);
        } else {
            roots.add (node);
        }
        return node;
    }

    /* Map well-known folders to the UI locale. Gmail/EDS often ship display
     * names in the account language; cached trees may also freeze an older
     * locale — call this whenever a Folder is shown, not only on Camel list. */
    public static void apply_folder_display_name (Folder folder) {
        switch (folder.kind) {
            case FolderKind.INBOX: {
                var name = folder.name.down ();
                if (name == "inbox" || name == "posta in arrivo" || name == "in arrivo")
                    folder.name = C_("Mail folder", "Inbox");
                break;
            }
            case FolderKind.DRAFTS:
                folder.name = C_("Mail folder", "Drafts");
                break;
            case FolderKind.SENT:
                folder.name = C_("Mail folder", "Sent");
                break;
            case FolderKind.TRASH:
                folder.name = C_("Mail folder", "Trash");
                break;
            case FolderKind.JUNK:
                folder.name = C_("Mail folder", "Junk");
                break;
            case FolderKind.ALL:
                folder.name = C_("Mail folder", "All Mail");
                break;
            case FolderKind.STARRED:
                folder.name = C_("Mail folder", "Starred");
                break;
            case FolderKind.IMPORTANT:
                folder.name = C_("Mail folder", "Important");
                break;
            case FolderKind.ARCHIVE:
                folder.name = C_("Mail folder", "Archive");
                break;
            case FolderKind.OUTBOX:
                folder.name = C_("Mail folder", "Outbox");
                break;
            default:
                break;
        }
    }

    private static bool gmail_is_root_special (Folder folder) {
        switch (folder.kind) {
            case FolderKind.INBOX:
            case FolderKind.DRAFTS:
            case FolderKind.SENT:
            case FolderKind.TRASH:
            case FolderKind.JUNK:
            case FolderKind.ARCHIVE:
            case FolderKind.ALL:
                return true;
            default:
                return false;
        }
    }

    private static void reshape_gmail_tree (GenericArray<FolderNode> roots) {
        FolderNode? ns = null;
        for (uint i = 0; i < roots.length; i++) {
            if (roots[i].folder.is_gmail_namespace) {
                ns = roots[i];
                break;
            }
        }
        if (ns == null) {
            for (uint i = 0; i < roots.length; i++)
                reshape_gmail_tree (roots[i].children);
            return;
        }

        var kept = new GenericArray<FolderNode> ();
        for (uint i = 0; i < ns.children.length; i++) {
            var child = ns.children[i];
            if (!gmail_is_root_special (child.folder)) {
                kept.add (child);
                continue;
            }
            if (!root_has_kind (roots, child.folder.kind))
                roots.add (child);
        }
        ns.children = kept;

        var top = new GenericArray<FolderNode> ();
        for (uint i = 0; i < roots.length; i++) {
            var node = roots[i];
            if (node == ns || gmail_is_root_special (node.folder))
                top.add (node);
            else
                ns.children.add (node);
        }
        if (roots.length > 0)
            roots.remove_range (0, roots.length);
        for (uint i = 0; i < top.length; i++)
            roots.add (top[i]);
    }

    private static bool root_has_kind (GenericArray<FolderNode> roots, FolderKind kind) {
        for (uint i = 0; i < roots.length; i++) {
            if (roots[i].folder.kind == kind)
                return true;
        }
        return false;
    }

    private static void sort_folder_nodes (GenericArray<FolderNode> nodes) {
        for (uint i = 1; i < nodes.length; i++) {
            var key = nodes[i];
            uint j = i;
            while (j > 0 && folder_node_compare (nodes[j - 1], key) > 0) {
                nodes[j] = nodes[j - 1];
                j--;
            }
            nodes[j] = key;
        }

        for (uint i = 0; i < nodes.length; i++)
            sort_folder_nodes (nodes[i].children);
    }

    private static int folder_node_compare (FolderNode a, FolderNode b) {
        int rank = a.folder.sort_rank - b.folder.sort_rank;
        if (rank != 0)
            return rank;

        return a.folder.name.collate (b.folder.name);
    }

    private static bool folder_is_heavy_root (Folder folder) {
        switch (folder.kind) {
            case FolderKind.ARCHIVE:
            case FolderKind.ALL:
            case FolderKind.JUNK:
            case FolderKind.TRASH:
            case FolderKind.SENT:
            case FolderKind.DRAFTS:
            case FolderKind.OUTBOX:
                return true;
            default:
                return false;
        }
    }

    private static void flatten_folder_nodes (
        GenericArray<FolderNode> nodes,
        uint indent,
        GenericArray<Folder> folders,
        bool under_inbox,
        bool under_heavy
    ) {
        for (uint i = 0; i < nodes.length; i++) {
            var node = nodes[i];
            var in_tree = under_inbox || node.folder.kind == FolderKind.INBOX;
            var heavy_branch = under_heavy || folder_is_heavy_root (node.folder);
            if (node.folder.hidden) {
                flatten_folder_nodes (node.children, indent, folders, in_tree, heavy_branch);
                continue;
            }

            node.folder.indent = indent;
            node.folder.watch_new_mail = !heavy_branch && !node.folder.is_gmail_namespace;
            folders.add (node.folder);
            flatten_folder_nodes (node.children, indent + 1, folders, in_tree, heavy_branch);
        }
    }
}
