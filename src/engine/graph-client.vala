/**
 * Microsoft Graph mail REST client (no Camel / evolution-ews).
 * Sync helpers for worker threads (MainLoop + Soup async).
 */
public errordomain LetterGraph.ApiError {
    HTTP,
    JSON,
    /** Delta token expired / invalid — caller must clear cursor and re-seed. */
    DELTA_GONE,
    /** 429, 502, 503, 504: the server is busy for a moment (retried). */
    BUSY
}

public class LetterGraph.ContactFolder : Object {
    public string id { get; set; default = ""; }
    public string display_name { get; set; default = ""; }
}

public class LetterGraph.ContactDetail : Object {
    public string label { get; set; default = ""; }
    public string value { get; set; default = ""; }
    /** "reach" or "other" — which card section shows this extra field. */
    public string section { get; set; default = ""; }
}

public class LetterGraph.BookContact : Object {
    public string id { get; set; default = ""; }
    public string name { get; set; default = ""; }
    public string given_name { get; set; default = ""; }
    public string surname { get; set; default = ""; }
    public string email { get; set; default = ""; }
    public string phone { get; set; default = ""; }
    public string company { get; set; default = ""; }
    public string job_title { get; set; default = ""; }
    public string department { get; set; default = ""; }
    public string address { get; set; default = ""; }
    public string notes { get; set; default = ""; }
    /** Basename of a picture in letter/contact-avatars, kept on this machine. */
    public string photo { get; set; default = ""; }
    /** Extra emails, phones, and labels the user added. */
    public GenericArray<ContactDetail> details = new GenericArray<ContactDetail> ();
    /** Outlook categories. Each one can become a section next to Favorites. */
    public GenericArray<string> categories = new GenericArray<string> ();

    public void split_name_if_needed () {
        if (this.given_name.strip ().length > 0 || this.surname.strip ().length > 0)
            return;
        var full = this.name.strip ();
        var space = full.index_of_char (' ');
        if (space > 0) {
            this.given_name = full.substring (0, space);
            this.surname = full.substring (space + 1).strip ();
        } else {
            this.given_name = full;
        }
    }

    public void join_name () {
        var given = this.given_name.strip ();
        var family = this.surname.strip ();
        if (given.length > 0 && family.length > 0)
            this.name = "%s %s".printf (given, family);
        else if (given.length > 0)
            this.name = given;
        else
            this.name = family;
    }

    public void add_detail (string label, string value, string section = "") {
        var text = value.strip ();
        var kind = label.strip ();
        if (text.length == 0 || kind.length == 0)
            return;
        for (uint i = 0; i < this.details.length; i++) {
            if (this.details[i].label == kind && this.details[i].value == text)
                return;
        }
        this.details.add (new ContactDetail () {
            label = kind,
            value = text,
            section = section,
        });
    }

    public void add_category (string raw) {
        var tag = raw.strip ();
        if (tag.length == 0)
            return;
        var key = tag.casefold ();
        for (uint i = 0; i < this.categories.length; i++) {
            if (this.categories[i].casefold () == key)
                return;
        }
        this.categories.add (tag);
    }
}

public class LetterGraph.FolderInfo : Object {
    public string id { get; set; }
    public string display_name { get; set; }
    public string? parent_id { get; set; }
    public int64 total_item_count { get; set; }
    public int64 unread_item_count { get; set; }
    public int64 child_folder_count { get; set; }
    public string? well_known_name { get; set; }
}

[Flags]
public enum LetterGraph.HeaderField {
    SUBJECT = 1 << 0,
    FROM = 1 << 1,
    TO = 1 << 2,
    DATE = 1 << 3,
    SEEN = 1 << 4,
    FLAGGED = 1 << 5,
    ATTACH = 1 << 6,
    PREVIEW = 1 << 7,
    MSGID = 1 << 8,
    CONVERSATION = 1 << 9,
    /** Set on every object parsed from Graph. Unset means “full snapshot”. */
    PARSED = 1 << 15
}

public class LetterGraph.MessageHeader : Object {
    public string id { get; set; }
    public string? subject { get; set; }
    public string? from { get; set; }
    public string? to { get; set; }
    public string? received { get; set; }
    public bool seen { get; set; }
    public bool flagged { get; set; }
    public bool has_attachment { get; set; }
    public string? internet_message_id { get; set; }
    /** Outlook conversation thread id (same across Inbox/Sent/Archive). */
    public string? conversation_id { get; set; }
    /** Graph bodyPreview — short plain snippet for the message list. */
    public string? preview { get; set; }
    /** HeaderField bits actually present on this JSON object. */
    public uint present { get; set; }
}

public class LetterGraph.MessageBody : Object {
    public string id { get; set; }
    public string? subject { get; set; }
    public string? from { get; set; }
    public string? to { get; set; }
    public string? cc { get; set; }
    public string? received { get; set; }
    public string content_type { get; set; default = "text"; }
    public string content { get; set; default = ""; }
    public string? internet_message_id { get; set; }
    public string? conversation_id { get; set; }
    /* "#microsoft.graph.eventMessageRequest" etc. for meeting mail. */
    public string? odata_type { get; set; }
    /* Meeting mail only: meetingRequest, meetingCancelled, meetingAccepted… */
    public string meeting_type { get; set; default = ""; }
    public GraphEvent? meeting_event { get; set; }
}

/** Compose autocomplete row from Contacts / People / directory users. */
public class LetterGraph.PersonHit : Object {
    public string name { get; set; default = ""; }
    public string email { get; set; default = ""; }
}

public class LetterGraph.GraphCalendar : Object {
    public string id = "";
    public string name = "";
    public string color = "#0078d4";
    public bool can_edit = true;
    public bool is_default;
    /* Empty when Graph does not say. A different address is a shared calendar. */
    public string owner_address = "";
}

public class LetterGraph.GraphEvent : Object {
    public string id = "";
    public string calendar_id = "";
    public string title = "";
    public int64 start_unix;
    public int64 end_unix;
    public bool all_day;
    public string location = "";
    public string notes = "";
    /* Letter event kind (EventKind id), "" when none. */
    public string kind = "";
    /* Minutes before the start; -1 when the reminder is off. */
    public int reminder = -1;
    /* Graph showAs: free, tentative, busy, oof, workingElsewhere. */
    public string show_as = "busy";
    /* The series this occurrence belongs to, "" for a single event. */
    public string series_id = "";
    /* Meeting: who is invited (JSON array as Graph sends it, "" none),
     * who organises it and the mailbox owner's own answer. */
    public string attendees = "";
    public string organizer = "";
    public bool is_organizer = true;
    public string my_response = "";
    /* iCalendar UID: what a mailed invitation calls this event. */
    public string ical_uid = "";
    /* Meeting answer mail only: the new time the guest proposes (0 none). */
    public int64 proposed_start;
    public int64 proposed_end;
}

/* A file attached to an event. data is null for Outlook items and links. */
public class LetterGraph.EventFile : Object {
    public string id = "";
    public string name = "";
    public string mime = "application/octet-stream";
    public int64 size;
    public bool is_inline;
    public string content_id = "";
    public Bytes? data;
}

/* An event's full notes and its files. */
public class LetterGraph.EventBody : Object {
    public string content = "";
    public bool is_html;
    public GenericArray<EventFile> files = new GenericArray<EventFile> ();
}

/* A recurring series as Outlook stores it: the rule and the first event. */
public class LetterGraph.GraphSeries : Object {
    public string id = "";
    /* patternedRecurrence, as JSON text. */
    public string recurrence = "";
    public int64 start_unix;
    public int64 end_unix;
    public bool all_day;
    public string ical_uid = "";
}

public class LetterGraph.Client : Object {
    /* Letter's private event property: the event kind. Outlook keeps it
     * with the event and never shows it; only Calendars.ReadWrite needed. */
    internal const string KIND_PROPERTY = "String {45c4dc6c-2d77-46d4-8653-c1c4912c9493} Name LetterKind";

    private Soup.Session session;
    private string access_token;

    public Client (string access_token) {
        this.access_token = access_token;
        this.session = new Soup.Session ();
        /* Large Archive pages can be slow; never hang forever with no log. */
        this.session.timeout = 90;
    }

    public void set_access_token (string token) {
        this.access_token = token;
    }

    public GenericArray<FolderInfo> list_mail_folders_sync (Cancellable? cancellable = null) throws GLib.Error {
        var list = new GenericArray<FolderInfo> ();
        var seen = new HashTable<string, uint8> (str_hash, str_equal);
        string? url = "https://graph.microsoft.com/v1.0/me/mailFolders"
            + "?$top=100&$select=id,displayName,parentFolderId,totalItemCount,unreadItemCount,childFolderCount"
            + "&$expand=childFolders($select=id,displayName,parentFolderId,totalItemCount,unreadItemCount,childFolderCount;$top=100)";
        while (url != null) {
            var obj = get_json_sync (url, cancellable);
            if (obj.has_member ("value")) {
                foreach (var node in obj.get_array_member ("value").get_elements ()) {
                    append_folder_tree (list, seen, node.get_object (), null);
                }
            }
            url = obj.has_member ("@odata.nextLink")
                ? obj.get_string_member ("@odata.nextLink") : null;
        }

        /* Expand only returns one child level — pull deeper trees when needed. */
        for (uint i = 0; i < list.length; i++) {
            var info = list[i];
            if (info.child_folder_count <= 0)
                continue;
            uint have = 0;
            for (uint j = 0; j < list.length; j++) {
                if (list[j].parent_id == info.id)
                    have++;
            }
            if (have >= (uint) info.child_folder_count)
                continue;
            fetch_child_folders_sync (list, seen, info.id, cancellable);
        }
        return list;
    }

    /* Fresh totalItemCount / unreadItemCount for one folder (not FolderInfo). */
    public FolderInfo get_mail_folder_sync (
        string folder_id,
        Cancellable? cancellable = null
    ) throws GLib.Error {
        var url = ("https://graph.microsoft.com/v1.0/me/mailFolders/%s"
            + "?$select=id,displayName,parentFolderId,totalItemCount,unreadItemCount,childFolderCount")
            .printf (Uri.escape_string (folder_id, null, false));
        var obj = get_json_sync (url, cancellable);
        return folder_from_object (obj, null);
    }

    /**
     * Merge Contacts + People + directory users for compose autocomplete.
     * Soft-fails individual sources (403 / no admin consent on GAL).
     */
    public GenericArray<PersonHit> search_people_for_compose_sync (
        string query,
        uint top = 12,
        Cancellable? cancellable = null
    ) throws GLib.Error {
        var hits = new GenericArray<PersonHit> ();
        var seen = new HashTable<string, uint8> (str_hash, str_equal);
        var q = query.strip ();
        if (q.length == 0)
            return hits;
        var limit = top > 0 ? top : 12;

        try {
            append_unique_people (hits, seen, search_contacts_sync (q, limit, cancellable));
        } catch (Error e) {
            debug ("Graph contacts search: %s", e.message);
        }
        try {
            append_unique_people (hits, seen, search_people_api_sync (q, limit, cancellable));
        } catch (Error e) {
            debug ("Graph people search: %s", e.message);
        }
        try {
            append_unique_people (hits, seen, search_users_sync (q, limit, cancellable));
        } catch (Error e) {
            debug ("Graph users/GAL search: %s", e.message);
        }
        return hits;
    }

    public GenericArray<PersonHit> search_contacts_sync (
        string query,
        uint top = 12,
        Cancellable? cancellable = null
    ) throws GLib.Error {
        var hits = new GenericArray<PersonHit> ();
        var raw = query.strip ();
        if (raw.length == 0)
            return hits;
        var limit = top > 0 ? top : 12;
        /* Prefer $search (name + addresses). startswith(displayName) misses
         * contacts whose display name does not begin with the needle. */
        Json.Object? obj = null;
        try {
            var search_url = ("https://graph.microsoft.com/v1.0/me/contacts"
                + "?$top=%u&$select=displayName,emailAddresses&$search=\"%s\"")
                .printf (limit, Uri.escape_string (raw, null, false));
            obj = get_json_sync_eventual (search_url, cancellable);
        } catch (Error e) {
            debug ("Graph contacts $search: %s", e.message);
            var q = escape_odata_string (raw);
            var url = ("https://graph.microsoft.com/v1.0/me/contacts"
                + "?$top=%u&$select=displayName,emailAddresses"
                + "&$filter=startswith(displayName,'%s')")
                .printf (limit, q);
            obj = get_json_sync (url, cancellable);
        }
        if (obj == null || !obj.has_member ("value"))
            return hits;
        foreach (var node in obj.get_array_member ("value").get_elements ())
            append_contact_emails (hits, node.get_object ());
        return hits;
    }

    public GenericArray<PersonHit> search_people_api_sync (
        string query,
        uint top = 12,
        Cancellable? cancellable = null
    ) throws GLib.Error {
        var hits = new GenericArray<PersonHit> ();
        var q = query.strip ();
        if (q.length == 0)
            return hits;
        var url = ("https://graph.microsoft.com/v1.0/me/people"
            + "?$top=%u&$select=displayName,scoredEmailAddresses"
            + "&$search=\"%s\"")
            .printf (
                top > 0 ? top : 12,
                Uri.escape_string (q, null, false)
            );
        var obj = get_json_sync_eventual (url, cancellable);
        if (!obj.has_member ("value"))
            return hits;
        foreach (var node in obj.get_array_member ("value").get_elements ()) {
            var o = node.get_object ();
            var name = string_member_or_null (o, "displayName") ?? "";
            if (!o.has_member ("scoredEmailAddresses")
                || o.get_member ("scoredEmailAddresses") == null
                || o.get_member ("scoredEmailAddresses").is_null ())
                continue;
            foreach (var en in o.get_array_member ("scoredEmailAddresses").get_elements ()) {
                var eo = en.get_object ();
                var addr = string_member_or_null (eo, "address");
                if (addr == null || addr.index_of_char ('@') <= 0)
                    continue;
                hits.add (new PersonHit () {
                    name = name,
                    email = addr,
                });
            }
        }
        return hits;
    }

    public GenericArray<PersonHit> search_users_sync (
        string query,
        uint top = 12,
        Cancellable? cancellable = null
    ) throws GLib.Error {
        var hits = new GenericArray<PersonHit> ();
        var q = query.strip ();
        if (q.length == 0)
            return hits;
        var search = "displayName:%s OR mail:%s OR userPrincipalName:%s".printf (q, q, q);
        var url = ("https://graph.microsoft.com/v1.0/users"
            + "?$top=%u&$select=displayName,mail,userPrincipalName,givenName,surname"
            + "&$search=%s")
            .printf (
                top > 0 ? top : 12,
                Uri.escape_string ("\"%s\"".printf (search), null, false)
            );
        Json.Object obj;
        try {
            obj = get_json_sync_eventual (url, cancellable);
        } catch (Error e) {
            var odata = escape_odata_string (q);
            var filter_url = ("https://graph.microsoft.com/v1.0/users"
                + "?$top=%u&$select=displayName,mail,userPrincipalName"
                + "&$filter=startswith(displayName,'%s') or startswith(mail,'%s') or startswith(userPrincipalName,'%s')")
                .printf (top > 0 ? top : 12, odata, odata, odata);
            obj = get_json_sync (filter_url, cancellable);
        }
        if (!obj.has_member ("value"))
            return hits;
        foreach (var node in obj.get_array_member ("value").get_elements ()) {
            var o = node.get_object ();
            var name = string_member_or_null (o, "displayName") ?? "";
            var mail = string_member_or_null (o, "mail");
            if (mail == null || mail.index_of_char ('@') <= 0)
                mail = string_member_or_null (o, "userPrincipalName");
            if (mail == null || mail.index_of_char ('@') <= 0)
                continue;
            hits.add (new PersonHit () {
                name = name,
                email = mail,
            });
        }
        return hits;
    }

    /* Raw RFC822 MIME for Save as EML. */
    public Bytes fetch_message_mime_sync (
        string message_id,
        Cancellable? cancellable = null
    ) throws GLib.Error {
        var url = "https://graph.microsoft.com/v1.0/me/messages/%s/$value".printf (
            Uri.escape_string (message_id, null, false)
        );
        var msg = new Soup.Message ("GET", url);
        msg.request_headers.append ("Authorization", "Bearer " + this.access_token);
        msg.request_headers.append ("Accept", "message/rfc822, application/octet-stream, */*");

        Bytes? bytes = null;
        Error? err = null;
        var loop = new MainLoop ();
        this.session.send_and_read_async.begin (msg, Priority.DEFAULT, cancellable, (obj, res) => {
            try {
                bytes = this.session.send_and_read_async.end (res);
            } catch (Error e) {
                err = e;
            }
            loop.quit ();
        });
        loop.run ();
        if (err != null)
            throw new ApiError.HTTP ("Graph MIME GET failed: %s".printf (err.message));
        if (bytes == null || bytes.get_size () == 0)
            throw new ApiError.HTTP ("Graph MIME GET returned empty body");
        if (msg.status_code < 200 || msg.status_code >= 300) {
            throw new ApiError.HTTP (
                "Graph MIME HTTP %u: %s".printf (
                    msg.status_code,
                    bytes_to_utf8 (bytes.get_data ())
                )
            );
        }
        return bytes;
    }

    private static void append_unique_people (
        GenericArray<PersonHit> dest,
        HashTable<string, uint8> seen,
        GenericArray<PersonHit> src
    ) {
        for (uint i = 0; i < src.length; i++) {
            var email = src[i].email.strip ().down ();
            if (email.length == 0 || seen.contains (email))
                continue;
            seen.set (email, 1);
            dest.add (src[i]);
        }
    }

    /**
     * Personal contact folders (not the default Contacts folder).
     * The default book is /me/contacts and is added by the caller.
     */
    public GenericArray<ContactFolder> list_contact_folders_sync (
        Cancellable? cancellable = null
    ) throws GLib.Error {
        var folders = new GenericArray<ContactFolder> ();
        var seen = new HashTable<string, uint8> (str_hash, str_equal);
        string? url = "https://graph.microsoft.com/v1.0/me/contactFolders"
            + "?$top=50&$select=id,displayName";
        var pages = 0;
        while (url != null && pages < 40) {
            if (cancellable != null && cancellable.is_cancelled ())
                throw new IOError.CANCELLED ("cancelled");
            var obj = get_json_sync (url, cancellable);
            pages++;
            if (obj.has_member ("value")) {
                foreach (var node in obj.get_array_member ("value").get_elements ()) {
                    if (node.get_node_type () != Json.NodeType.OBJECT)
                        continue;
                    var o = node.get_object ();
                    var id = string_member_or_null (o, "id");
                    if (id == null || id.length == 0 || seen.contains (id))
                        continue;
                    seen.set (id, 1);
                    var name = string_member_or_null (o, "displayName") ?? "";
                    folders.add (new ContactFolder () {
                        id = id,
                        display_name = name.strip ().length > 0 ? name.strip () : id,
                    });
                }
            }
            url = string_member_or_null (obj, "@odata.nextLink");
        }
        folders.sort_with_data ((a, b) => a.display_name.collate (b.display_name));
        return folders;
    }

    /**
     * Contacts in the default folder (folder_id empty) or in one contactFolder.
     * Phone-only cards are kept. Sorted by display name.
     */
    public GenericArray<BookContact> list_book_contacts_sync (
        string folder_id,
        Cancellable? cancellable = null
    ) throws GLib.Error {
        var people = new GenericArray<BookContact> ();
        var select = "id,displayName,givenName,surname,companyName,jobTitle,department,personalNotes,businessAddress,emailAddresses,businessPhones,mobilePhone,homePhones,categories";
        string? url;
        if (folder_id.length == 0) {
            url = "https://graph.microsoft.com/v1.0/me/contacts?$top=100&$select=%s".printf (select);
        } else {
            url = "https://graph.microsoft.com/v1.0/me/contactFolders/%s/contacts?$top=100&$select=%s".printf (
                Uri.escape_string (folder_id, null, false),
                select
            );
        }
        var pages = 0;
        while (url != null && pages < 100) {
            if (cancellable != null && cancellable.is_cancelled ())
                throw new IOError.CANCELLED ("cancelled");
            var obj = get_json_sync (url, cancellable);
            pages++;
            if (obj.has_member ("value")) {
                foreach (var node in obj.get_array_member ("value").get_elements ()) {
                    if (node.get_node_type () != Json.NodeType.OBJECT)
                        continue;
                    var card = book_contact_from_json (node.get_object ());
                    if (card != null)
                        people.add (card);
                }
            }
            url = string_member_or_null (obj, "@odata.nextLink");
        }
        people.sort_with_data ((a, b) => a.name.collate (b.name));
        return people;
    }

    /**
     * Organization directory (GAL) as people cards. User.ReadBasic.All.
     * Mailboxes only: guests without a real SMTP address are left out.
     */
    public GenericArray<BookContact> list_gal_contacts_sync (
        Cancellable? cancellable = null
    ) throws GLib.Error {
        var people = new GenericArray<BookContact> ();
        var seen = new HashTable<string, uint8> (str_hash, str_equal);
        string? url = "https://graph.microsoft.com/v1.0/users"
            + "?$top=100&$select=id,displayName,givenName,surname,mail,userPrincipalName";
        var pages = 0;
        while (url != null && pages < 100) {
            if (cancellable != null && cancellable.is_cancelled ())
                throw new IOError.CANCELLED ("cancelled");
            var obj = get_json_sync (url, cancellable);
            pages++;
            if (obj.has_member ("value")) {
                foreach (var node in obj.get_array_member ("value").get_elements ()) {
                    if (node.get_node_type () != Json.NodeType.OBJECT)
                        continue;
                    var card = gal_contact_from_json (node.get_object ());
                    if (card == null || seen.contains (card.email.down ()))
                        continue;
                    seen.set (card.email.down (), 1);
                    people.add (card);
                }
            }
            url = string_member_or_null (obj, "@odata.nextLink");
        }
        people.sort_with_data ((a, b) => a.name.collate (b.name));
        return people;
    }

    /** Calendars on the signed-in mailbox. Calendars.ReadWrite. */
    public GenericArray<GraphCalendar> list_calendars_sync (
        Cancellable? cancellable = null
    ) throws GLib.Error {
        var list = new GenericArray<GraphCalendar> ();
        var seen = new HashTable<string, uint8> (str_hash, str_equal);
        string? url = "https://graph.microsoft.com/v1.0/me/calendars"
            + "?$top=50&$select=id,name,color,hexColor,isDefaultCalendar,canEdit,owner";
        var pages = 0;
        while (url != null && pages < 20) {
            if (cancellable != null && cancellable.is_cancelled ())
                throw new IOError.CANCELLED ("cancelled");
            var obj = get_json_sync_prefer (url, calendar_prefer (), cancellable);
            pages++;
            if (obj.has_member ("value")) {
                foreach (var node in obj.get_array_member ("value").get_elements ()) {
                    if (node.get_node_type () != Json.NodeType.OBJECT)
                        continue;
                    var o = node.get_object ();
                    var id = string_member_or_null (o, "id");
                    if (id == null || id.length == 0 || seen.contains (id))
                        continue;
                    seen.set (id, 1);
                    var name = (string_member_or_null (o, "name") ?? "").strip ();
                    list.add (new GraphCalendar () {
                        id = id,
                        name = name.length > 0 ? name : _("Calendar"),
                        color = graph_calendar_color (o),
                        can_edit = bool_member (o, "canEdit", true),
                        is_default = bool_member (o, "isDefaultCalendar", false),
                        owner_address = calendar_owner_address (o),
                    });
                }
            }
            url = string_member_or_null (obj, "@odata.nextLink");
        }
        list.sort_with_data ((a, b) => {
            if (a.is_default != b.is_default)
                return a.is_default ? -1 : 1;
            return a.name.collate (b.name);
        });
        return list;
    }

    /**
     * Expanded instances in [start_iso, end_iso). Times are read in the
     * computer's Outlook timezone (Prefer header).
     */
    public void list_calendar_view_sync (
        string calendar_id,
        string start_iso,
        string end_iso,
        GenericArray<GraphEvent> into,
        Cancellable? cancellable = null
    ) throws GLib.Error {
        string? url = "https://graph.microsoft.com/v1.0/me/calendars/%s/calendarView?startDateTime=%s&endDateTime=%s&$top=100&$select=id,subject,start,end,isAllDay,location,bodyPreview,isCancelled,isReminderOn,reminderMinutesBeforeStart,showAs,type,seriesMasterId,attendees,organizer,isOrganizer,responseStatus,iCalUId&$expand=%s".printf (
            Uri.escape_string (calendar_id, null, false),
            Uri.escape_string (start_iso, null, false),
            Uri.escape_string (end_iso, null, false),
            Uri.escape_string ("singleValueExtendedProperties($filter=id eq '%s')".printf (KIND_PROPERTY), null, false)
        );
        var pages = 0;
        while (url != null && pages < 30) {
            if (cancellable != null && cancellable.is_cancelled ())
                throw new IOError.CANCELLED ("cancelled");
            var obj = get_json_sync_prefer (url, calendar_prefer (), cancellable);
            pages++;
            if (obj.has_member ("value")) {
                foreach (var node in obj.get_array_member ("value").get_elements ()) {
                    if (node.get_node_type () != Json.NodeType.OBJECT)
                        continue;
                    var hit = graph_event_from_json (node.get_object (), calendar_id);
                    if (hit != null)
                        into.add (hit);
                }
            }
            url = string_member_or_null (obj, "@odata.nextLink");
        }
    }

    /**
     * The series behind occurrences seen in a calendar view: their rule and
     * first event. One filtered list per calendar; a mailbox that refuses
     * the filter is asked series by series.
     */
    public void list_series_sync (
        string calendar_id,
        GenericArray<string> wanted,
        GenericArray<GraphSeries> into,
        Cancellable? cancellable = null
    ) throws GLib.Error {
        if (wanted.length == 0)
            return;
        var select = "id,recurrence,start,end,isAllDay,iCalUId";
        try {
            string? url = "https://graph.microsoft.com/v1.0/me/calendars/%s/events?$filter=%s&$select=%s&$top=100".printf (
                Uri.escape_string (calendar_id, null, false),
                Uri.escape_string ("type eq 'seriesMaster'", null, false),
                select
            );
            var pages = 0;
            while (url != null && pages < 20) {
                var obj = get_json_sync_prefer (url, calendar_prefer (), cancellable);
                pages++;
                if (obj.has_member ("value")) {
                    foreach (var node in obj.get_array_member ("value").get_elements ()) {
                        if (node.get_node_type () != Json.NodeType.OBJECT)
                            continue;
                        var hit = graph_series_from_json (node.get_object ());
                        if (hit != null)
                            into.add (hit);
                    }
                }
                url = string_member_or_null (obj, "@odata.nextLink");
            }
            return;
        } catch (Error e) {
            if (e is IOError.CANCELLED)
                throw e;
            debug ("Series list filter refused, one by one: %s", e.message);
        }
        for (uint i = 0; i < wanted.length && i < 50; i++) {
            var url = "https://graph.microsoft.com/v1.0/me/events/%s?$select=%s".printf (
                Uri.escape_string (wanted[i], null, false),
                select
            );
            try {
                var hit = graph_series_from_json (get_json_sync_prefer (url, calendar_prefer (), cancellable));
                if (hit != null)
                    into.add (hit);
            } catch (Error e) {
                if (e is IOError.CANCELLED)
                    throw e;
                warning ("Series “%s”: %s", wanted[i], e.message);
            }
        }
    }

    internal static GraphSeries? graph_series_from_json (Json.Object o) {
        var id = string_member_or_null (o, "id") ?? "";
        if (id.length == 0 || !o.has_member ("recurrence") || o.get_member ("recurrence").get_node_type () != Json.NodeType.OBJECT)
            return null;
        var all_day = bool_member (o, "isAllDay", false);
        var start = graph_clock (o, "start", all_day);
        var end = graph_clock (o, "end", all_day);
        if (start == null || end == null)
            return null;
        if (all_day)
            end = end.add_minutes (-1);
        var generator = new Json.Generator ();
        generator.set_root (o.get_member ("recurrence"));
        return new GraphSeries () {
            id = id,
            recurrence = generator.to_data (null),
            start_unix = start.to_unix (),
            end_unix = end.to_unix (),
            all_day = all_day,
            ical_uid = string_member_or_null (o, "iCalUId") ?? "",
        };
    }

    /**
     * Create or update one event. same_calendar patches the existing id;
     * a different calendar creates a new event (caller deletes the old one).
     */
    public string save_calendar_event_sync (
        string calendar_id,
        string? event_id,
        bool same_calendar,
        string title,
        DateTime? start,
        DateTime? end,
        bool all_day,
        string location,
        string? notes,
        string? kind,
        int? reminder,
        string? show_as,
        string? recurrence = null,
        bool wall_clock = false,
        string? attendees = null,
        Cancellable? cancellable = null
    ) throws GLib.Error {
        var body = calendar_event_json (title, start, end, all_day, location, notes, kind, reminder, show_as, recurrence, wall_clock, attendees);
        if (same_calendar && event_id != null && event_id.length > 0) {
            var url = "https://graph.microsoft.com/v1.0/me/events/%s".printf (
                Uri.escape_string (event_id, null, false)
            );
            patch_json_sync (url, body, cancellable);
            return event_id;
        }
        var url = "https://graph.microsoft.com/v1.0/me/calendars/%s/events".printf (
            Uri.escape_string (calendar_id, null, false)
        );
        var created = post_json_object_sync (url, body, cancellable);
        return string_member_or_null (created, "id") ?? "";
    }

    /** A calendar on the signed-in mailbox. The default calendar cannot be deleted. */
    public string create_calendar_sync (
        string name,
        Cancellable? cancellable = null
    ) throws GLib.Error {
        var body = new Json.Object ();
        body.set_string_member ("name", name);
        var node = new Json.Node (Json.NodeType.OBJECT);
        node.set_object (body);
        var generator = new Json.Generator ();
        generator.set_root (node);
        var created = post_json_object_sync (
            "https://graph.microsoft.com/v1.0/me/calendars",
            generator.to_data (null),
            cancellable
        );
        return string_member_or_null (created, "id") ?? "";
    }

    public void delete_calendar_sync (
        string calendar_id,
        Cancellable? cancellable = null
    ) throws GLib.Error {
        var url = "https://graph.microsoft.com/v1.0/me/calendars/%s".printf (
            Uri.escape_string (calendar_id, null, false)
        );
        request_json_sync ("DELETE", url, null, cancellable);
    }

    public void delete_calendar_event_sync (
        string event_id,
        Cancellable? cancellable = null
    ) throws GLib.Error {
        var url = "https://graph.microsoft.com/v1.0/me/events/%s".printf (
            Uri.escape_string (event_id, null, false)
        );
        request_json_sync ("DELETE", url, null, cancellable);
    }

    /* Full notes and files of an event (the calendar view only has a
     * plain preview). Files come with their bytes. */
    public EventBody fetch_event_body_sync (string event_id, Cancellable? cancellable = null) throws GLib.Error {
        var url = "https://graph.microsoft.com/v1.0/me/events/%s?$select=body,hasAttachments&$expand=attachments".printf (
            Uri.escape_string (event_id, null, false));
        var o = get_json_sync (url, cancellable);
        return event_body_from_json (o);
    }

    internal static EventBody event_body_from_json (Json.Object o) {
        var result = new EventBody ();
        if (o.has_member ("body") && o.get_member ("body").get_node_type () == Json.NodeType.OBJECT) {
            var body = o.get_object_member ("body");
            result.is_html = (string_member_or_null (body, "contentType") ?? "").down () == "html";
            result.content = string_member_or_null (body, "content") ?? "";
        }
        if (o.has_member ("attachments") && o.get_member ("attachments").get_node_type () == Json.NodeType.ARRAY) {
            foreach (var node in o.get_array_member ("attachments").get_elements ()) {
                if (node.get_node_type () != Json.NodeType.OBJECT)
                    continue;
                var a = node.get_object ();
                var file = new EventFile () {
                    id = string_member_or_null (a, "id") ?? "",
                    name = string_member_or_null (a, "name") ?? _("Attachment"),
                    mime = string_member_or_null (a, "contentType") ?? "application/octet-stream",
                    size = a.has_member ("size") && a.get_member ("size").get_value_type () == typeof (int64) ? a.get_int_member ("size") : 0,
                    is_inline = bool_member (a, "isInline", false),
                    content_id = string_member_or_null (a, "contentId") ?? "",
                };
                var bytes = string_member_or_null (a, "contentBytes");
                if (bytes != null && bytes.length > 0)
                    file.data = new Bytes.take (Base64.decode (bytes));
                if (file.id.length > 0)
                    result.files.add (file);
            }
        }
        return result;
    }

    /* Attach a file to an event; big ones go through an upload session.
     * Returns the new attachment id when Graph says it. */
    public string add_event_attachment_sync (
        string event_id,
        string filename,
        string mime_type,
        Bytes data,
        bool is_inline = false,
        string? content_id = null,
        Cancellable? cancellable = null
    ) throws GLib.Error {
        var base_url = "https://graph.microsoft.com/v1.0/me/events/%s/attachments".printf (
            Uri.escape_string (event_id, null, false));
        unowned uint8[] raw = data.get_data ();
        if (raw.length <= INLINE_ATTACHMENT_MAX) {
            var body = ("{\"@odata.type\":\"#microsoft.graph.fileAttachment\","
                + "\"name\":\"%s\",\"contentType\":\"%s\",\"contentBytes\":\"%s\"%s}").printf (
                escape_json_string (filename),
                escape_json_string (mime_type),
                Base64.encode (raw),
                inline_attachment_json (is_inline, content_id)
            );
            var created = post_json_object_sync (base_url, body, cancellable);
            return string_member_or_null (created, "id") ?? "";
        }
        var meta = ("{\"AttachmentItem\":{\"attachmentType\":\"file\",\"name\":\"%s\",\"size\":%d,\"contentType\":\"%s\"%s}}").printf (
            escape_json_string (filename),
            raw.length,
            escape_json_string (mime_type),
            inline_attachment_json (is_inline, content_id)
        );
        var session = post_json_object_sync (base_url + "/createUploadSession", meta, cancellable);
        var upload_url = string_member_or_null (session, "uploadUrl");
        if (upload_url == null || upload_url.length == 0)
            throw new ApiError.JSON ("Graph createUploadSession missing uploadUrl");
        size_t offset = 0;
        while (offset < (size_t) raw.length) {
            if (cancellable != null && cancellable.is_cancelled ())
                throw new IOError.CANCELLED ("Cancelled");
            var end = size_t.min (offset + UPLOAD_CHUNK_SIZE, (size_t) raw.length);
            put_upload_chunk_sync (upload_url, data.slice ((int) offset, (int) end), offset, end - 1, (size_t) raw.length, cancellable);
            offset = end;
        }
        return "";
    }

    /** Sets a meeting's invitees: Outlook mails the invitations now. */
    public void set_event_attendees_sync (string event_id, string attendees, Cancellable? cancellable = null) throws GLib.Error {
        var root = new Json.Object ();
        root.set_array_member ("attendees", graph_attendees (attendees));
        var node = new Json.Node (Json.NodeType.OBJECT);
        node.set_object (root);
        var url = "https://graph.microsoft.com/v1.0/me/events/%s".printf (Uri.escape_string (event_id, null, false));
        patch_json_sync (url, Json.to_string (node, false), cancellable);
    }

    public void delete_event_attachment_sync (string event_id, string attachment_id, Cancellable? cancellable = null) throws GLib.Error {
        var url = "https://graph.microsoft.com/v1.0/me/events/%s/attachments/%s".printf (
            Uri.escape_string (event_id, null, false),
            Uri.escape_string (attachment_id, null, false));
        request_json_sync ("DELETE", url, null, cancellable);
    }

    internal static GraphEvent? graph_event_from_json (Json.Object o, string calendar_id, bool keep_cancelled = false) {
        if (!keep_cancelled && bool_member (o, "isCancelled", false))
            return null;
        var id = string_member_or_null (o, "id") ?? "";
        if (id.length == 0)
            return null;
        var all_day = bool_member (o, "isAllDay", false);
        var start = graph_clock (o, "start", all_day);
        var end = graph_clock (o, "end", all_day);
        if (start == null || end == null)
            return null;
        if (all_day)
            end = end.add_minutes (-1);
        var title = (string_member_or_null (o, "subject") ?? "").strip ();
        var place = "";
        if (o.has_member ("location") && o.get_member ("location") != null
            && !o.get_member ("location").is_null ()
            && o.get_member ("location").get_node_type () == Json.NodeType.OBJECT) {
            place = (string_member_or_null (o.get_object_member ("location"), "displayName") ?? "").strip ();
        }
        return new GraphEvent () {
            id = id,
            calendar_id = calendar_id,
            title = title.length > 0 ? title : _("Event"),
            start_unix = start.to_unix (),
            end_unix = end.to_unix (),
            all_day = all_day,
            location = place,
            notes = (string_member_or_null (o, "bodyPreview") ?? "").strip (),
            kind = extended_value (o, KIND_PROPERTY),
            reminder = bool_member (o, "isReminderOn", false) && o.has_member ("reminderMinutesBeforeStart")
                && o.get_member ("reminderMinutesBeforeStart").get_value_type () == typeof (int64)
                ? (int) o.get_int_member ("reminderMinutesBeforeStart").clamp (0, 60 * 24 * 60) : -1,
            show_as = string_member_or_null (o, "showAs") ?? "busy",
            series_id = string_member_or_null (o, "seriesMasterId") ?? "",
            attendees = attendees_text (o),
            organizer = organizer_text (o),
            is_organizer = bool_member (o, "isOrganizer", true),
            my_response = response_text (o),
            ical_uid = string_member_or_null (o, "iCalUId") ?? "",
        };
    }

    /* attendees as a compact list: [{"name","email","type","response"}]. */
    private static string attendees_text (Json.Object o) {
        if (!o.has_member ("attendees") || o.get_member ("attendees").get_node_type () != Json.NodeType.ARRAY)
            return "";
        var list = new Json.Array ();
        foreach (var node in o.get_array_member ("attendees").get_elements ()) {
            if (node.get_node_type () != Json.NodeType.OBJECT)
                continue;
            var a = node.get_object ();
            var mail = a.has_member ("emailAddress") && a.get_member ("emailAddress").get_node_type () == Json.NodeType.OBJECT
                ? a.get_object_member ("emailAddress") : null;
            var address = mail != null ? (string_member_or_null (mail, "address") ?? "") : "";
            if (address.length == 0)
                continue;
            var entry = new Json.Object ();
            entry.set_string_member ("name", mail != null ? (string_member_or_null (mail, "name") ?? "") : "");
            entry.set_string_member ("email", address);
            entry.set_string_member ("type", string_member_or_null (a, "type") ?? "required");
            entry.set_string_member ("response", response_text (a));
            int64 from = 0, to = 0;
            if (proposed_slot (a, out from, out to)) {
                entry.set_int_member ("proposed_start", from);
                entry.set_int_member ("proposed_end", to);
            }
            list.add_object_element (entry);
        }
        if (list.get_length () == 0)
            return "";
        var node = new Json.Node (Json.NodeType.ARRAY);
        node.set_array (list);
        return Json.to_string (node, false);
    }

    /* proposedNewTime: a guest's counter-proposal (attendee or answer mail). */
    internal static bool proposed_slot (Json.Object o, out int64 start, out int64 end) {
        start = 0;
        end = 0;
        if (!o.has_member ("proposedNewTime") || o.get_member ("proposedNewTime").get_node_type () != Json.NodeType.OBJECT)
            return false;
        var slot = o.get_object_member ("proposedNewTime");
        var from = graph_clock (slot, "start", false);
        var to = graph_clock (slot, "end", false);
        if (from == null || to == null || to.compare (from) <= 0)
            return false;
        start = from.to_unix ();
        end = to.to_unix ();
        return true;
    }

    private static string response_text (Json.Object o) {
        if (!o.has_member ("status") && !o.has_member ("responseStatus"))
            return "";
        var key = o.has_member ("responseStatus") ? "responseStatus" : "status";
        var node = o.get_member (key);
        if (node == null || node.get_node_type () != Json.NodeType.OBJECT)
            return "";
        return string_member_or_null (node.get_object (), "response") ?? "";
    }

    private static string organizer_text (Json.Object o) {
        if (!o.has_member ("organizer") || o.get_member ("organizer").get_node_type () != Json.NodeType.OBJECT)
            return "";
        var org = o.get_object_member ("organizer");
        if (!org.has_member ("emailAddress") || org.get_member ("emailAddress").get_node_type () != Json.NodeType.OBJECT)
            return "";
        var mail = org.get_object_member ("emailAddress");
        var name = string_member_or_null (mail, "name") ?? "";
        var address = string_member_or_null (mail, "address") ?? "";
        if (name.length > 0 && address.length > 0 && name.down () != address.down ())
            return "%s <%s>".printf (name, address);
        return address.length > 0 ? address : name;
    }

    /* The event (or series) a mailed invitation stands for, by its
     * iCalendar UID; null when Outlook has no such event. */
    public string? find_event_by_uid_sync (string uid, Cancellable? cancellable = null) throws GLib.Error {
        var url = "https://graph.microsoft.com/v1.0/me/events?$top=5&$select=id,type&$filter=%s".printf (
            Uri.escape_string ("iCalUId eq '%s'".printf (uid.replace ("'", "''")), null, false)
        );
        var obj = get_json_sync_prefer (url, calendar_prefer (), cancellable);
        if (!obj.has_member ("value"))
            return null;
        foreach (var node in obj.get_array_member ("value").get_elements ()) {
            if (node.get_node_type () != Json.NodeType.OBJECT)
                continue;
            var id = string_member_or_null (node.get_object (), "id");
            if (id != null && id.length > 0)
                return id;
        }
        return null;
    }

    /* The mailbox owner answers an invitation; Outlook tells the organiser. */
    public void respond_event_sync (string event_id, string response, Cancellable? cancellable = null) throws GLib.Error {
        string action;
        switch (response) {
        case "accepted":
            action = "accept";
            break;
        case "tentativelyAccepted":
            action = "tentativelyAccept";
            break;
        case "declined":
            action = "decline";
            break;
        default:
            return;
        }
        var url = "https://graph.microsoft.com/v1.0/me/events/%s/%s".printf (
            Uri.escape_string (event_id, null, false), action
        );
        request_json_sync ("POST", url, "{\"sendResponse\":true}", cancellable);
    }

    private static string extended_value (Json.Object o, string property) {
        if (!o.has_member ("singleValueExtendedProperties"))
            return "";
        var node = o.get_member ("singleValueExtendedProperties");
        if (node == null || node.get_node_type () != Json.NodeType.ARRAY)
            return "";
        var wanted = property.casefold ();
        foreach (var item in node.get_array ().get_elements ()) {
            if (item.get_node_type () != Json.NodeType.OBJECT)
                continue;
            var entry = item.get_object ();
            if ((string_member_or_null (entry, "id") ?? "").casefold () == wanted)
                return (string_member_or_null (entry, "value") ?? "").strip ();
        }
        return "";
    }

    /* start null: leave the times alone. recurrence null leaves the rule
     * alone, "" makes the event single, else a patternedRecurrence (JSON).
     * wall_clock: timed series go out in the local zone, so occurrences keep
     * their hour across daylight saving changes. */
    internal static string calendar_event_json (
        string title,
        DateTime? start,
        DateTime? end,
        bool all_day,
        string location,
        string? notes,
        string? kind = null,
        int? reminder = null,
        string? show_as = null,
        string? recurrence = null,
        bool wall_clock = false,
        string? attendees = null
    ) {
        var root = new Json.Object ();
        /* null: leave the invitees alone; else Letter's compact list. Outlook
         * sends the invitations (and updates) itself. */
        if (attendees != null)
            root.set_array_member ("attendees", graph_attendees (attendees));
        if (start != null && end != null)
            write_times (root, start, end, all_day, wall_clock);
        var place = new Json.Object ();
        place.set_string_member ("displayName", location);
        root.set_string_member ("subject", title);
        root.set_object_member ("location", place);
        if (recurrence != null) {
            Json.Node? rule = null;
            if (recurrence.length > 0) {
                try {
                    var parser = new Json.Parser ();
                    parser.load_from_data (recurrence);
                    rule = parser.get_root ().copy ();
                } catch (Error e) {
                    warning ("Recurrence: %s", e.message);
                }
            }
            if (rule != null)
                root.set_member ("recurrence", rule);
            else if (recurrence.length == 0)
                root.set_null_member ("recurrence");
        }
        return finish_event_json (root, notes, kind, reminder, show_as);
    }

    private static Json.Array graph_attendees (string text) {
        var list = new Json.Array ();
        if (text.length == 0)
            return list;
        try {
            var parser = new Json.Parser ();
            parser.load_from_data (text);
            foreach (var node in parser.get_root ().get_array ().get_elements ()) {
                var a = node.get_object ();
                var mail = new Json.Object ();
                mail.set_string_member ("address", string_member_or_null (a, "email") ?? "");
                mail.set_string_member ("name", string_member_or_null (a, "name") ?? "");
                var entry = new Json.Object ();
                entry.set_object_member ("emailAddress", mail);
                entry.set_string_member ("type", string_member_or_null (a, "type") ?? "required");
                list.add_object_element (entry);
            }
        } catch (Error e) {
            warning ("Attendees: %s", e.message);
        }
        return list;
    }

    /* The zone Outlook should use for a series: its own name when known. */
    public static string series_zone () {
        var zone = outlook_timezone ();
        if (zone != "UTC")
            return zone;
        var id = new DateTime.now_local ().get_timezone ().get_identifier ();
        return id.length > 0 ? id : "UTC";
    }

    private static void write_times (Json.Object root, DateTime start, DateTime end, bool all_day, bool wall_clock) {
        var start_o = new Json.Object ();
        var end_o = new Json.Object ();
        if (all_day) {
            /* All-day dates are floating: midnight to midnight, labelled with
             * the local zone when Outlook knows its name. */
            var zone = outlook_timezone ();
            var exclusive = end.add_minutes (1);
            start_o.set_string_member ("dateTime", start.format ("%Y-%m-%dT00:00:00"));
            end_o.set_string_member ("dateTime", exclusive.format ("%Y-%m-%dT00:00:00"));
            start_o.set_string_member ("timeZone", zone);
            end_o.set_string_member ("timeZone", zone);
        } else if (wall_clock) {
            var zone = series_zone ();
            start_o.set_string_member ("dateTime", start.format ("%Y-%m-%dT%H:%M:%S"));
            end_o.set_string_member ("dateTime", end.format ("%Y-%m-%dT%H:%M:%S"));
            start_o.set_string_member ("timeZone", zone);
            end_o.set_string_member ("timeZone", zone);
        } else {
            /* Timed events go out in UTC: exact whatever the local zone, and
             * Outlook shows them in each reader's own zone. */
            start_o.set_string_member ("dateTime", start.to_utc ().format ("%Y-%m-%dT%H:%M:%S"));
            end_o.set_string_member ("dateTime", end.to_utc ().format ("%Y-%m-%dT%H:%M:%S"));
            start_o.set_string_member ("timeZone", "UTC");
            end_o.set_string_member ("timeZone", "UTC");
        }
        root.set_boolean_member ("isAllDay", all_day);
        root.set_object_member ("start", start_o);
        root.set_object_member ("end", end_o);
    }

    /* Notes starting with this travel as HTML (the rich notes editor). */
    public const string HTML_NOTES = "\x1ehtml:";

    private static string finish_event_json (Json.Object root, string? notes, string? kind, int? reminder, string? show_as) {
        /* null notes: leave the body alone. */
        if (notes != null) {
            var body = new Json.Object ();
            if (notes.has_prefix (HTML_NOTES)) {
                body.set_string_member ("contentType", "html");
                body.set_string_member ("content", notes.substring (HTML_NOTES.length));
            } else {
                body.set_string_member ("contentType", "text");
                body.set_string_member ("content", notes);
            }
            root.set_object_member ("body", body);
        }
        /* null: leave alone. -1 turns the reminder off. */
        if (reminder != null) {
            root.set_boolean_member ("isReminderOn", reminder >= 0);
            if (reminder >= 0)
                root.set_int_member ("reminderMinutesBeforeStart", reminder);
        }
        if (show_as != null && show_as.length > 0)
            root.set_string_member ("showAs", show_as);
        /* null kind: leave it alone; "" clears it. */
        if (kind != null) {
            var prop = new Json.Object ();
            prop.set_string_member ("id", KIND_PROPERTY);
            prop.set_string_member ("value", kind);
            var props = new Json.Array ();
            props.add_object_element (prop);
            root.set_array_member ("singleValueExtendedProperties", props);
        }
        var generator = new Json.Generator ();
        var node = new Json.Node (Json.NodeType.OBJECT);
        node.set_object (root);
        generator.set_root (node);
        size_t length;
        return generator.to_data (out length);
    }

    private static DateTime? graph_clock (Json.Object parent, string member, bool all_day) {
        if (!parent.has_member (member) || parent.get_member (member) == null
            || parent.get_member (member).is_null ()
            || parent.get_member (member).get_node_type () != Json.NodeType.OBJECT)
            return null;
        var clock = parent.get_object_member (member);
        var raw = string_member_or_null (clock, "dateTime") ?? "";
        if (raw.length < 16)
            return null;
        int year = 0, month = 0, day = 0, hour = 0, minute = 0;
        if (!int.try_parse (raw.substring (0, 4), out year, null, 10)
            || !int.try_parse (raw.substring (5, 2), out month, null, 10)
            || !int.try_parse (raw.substring (8, 2), out day, null, 10)
            || !int.try_parse (raw.substring (11, 2), out hour, null, 10)
            || !int.try_parse (raw.substring (14, 2), out minute, null, 10))
            return null;
        if (month < 1 || month > 12 || day < 1 || day > 31 || hour > 23 || minute > 59)
            return null;
        if (all_day) {
            /* A date, not an instant. If Graph shifted the midnight into the
             * requested zone, the nearest midnight is the intended day. */
            var date = new DateTime.local (year, month, day, 0, 0, 0);
            if (date != null && hour >= 12)
                date = date.add_days (1);
            return date;
        }
        /* The response names the zone it used: ours when the Prefer header
         * was honoured, UTC otherwise (and for zones Outlook can't name). */
        var zone = (string_member_or_null (clock, "timeZone") ?? "UTC").strip ();
        if (zone == "" || zone == "UTC" || zone == "Etc/UTC" || zone == "tzone://Microsoft/Utc")
            return new DateTime.utc (year, month, day, hour, minute, 0)?.to_local ();
        if (zone == outlook_timezone ())
            return new DateTime.local (year, month, day, hour, minute, 0);
        TimeZone tz;
        try {
            tz = new TimeZone.identifier (zone);
        } catch (Error e) {
            /* A Windows zone name GLib can't read: trust the Prefer header. */
            return new DateTime.local (year, month, day, hour, minute, 0);
        }
        return new DateTime (tz, year, month, day, hour, minute, 0)?.to_local ();
    }

    private static string calendar_owner_address (Json.Object o) {
        if (!o.has_member ("owner"))
            return "";
        var owner = o.get_member ("owner");
        if (owner.get_node_type () != Json.NodeType.OBJECT)
            return "";
        var card = owner.get_object ();
        if (!card.has_member ("emailAddress"))
            return "";
        var email = card.get_member ("emailAddress");
        if (email.get_node_type () != Json.NodeType.OBJECT)
            return "";
        return (string_member_or_null (email.get_object (), "address") ?? "").strip ();
    }

    private static string graph_calendar_color (Json.Object o) {
        var hex = (string_member_or_null (o, "hexColor") ?? "").strip ();
        if (hex.length == 6)
            hex = "#" + hex;
        if (hex.length == 7 && hex.get_char (0) == '#')
            return hex.down ();
        switch ((string_member_or_null (o, "color") ?? "").down ()) {
        case "lightgreen":
            return "#498205";
        case "lightorange":
            return "#da3b01";
        case "lightgray":
        case "lightgrey":
            return "#767676";
        case "lightyellow":
            return "#ffb900";
        case "lightteal":
            return "#00b7c3";
        case "lightpink":
            return "#e3008c";
        case "lightbrown":
            return "#8e562e";
        case "lightred":
            return "#d13438";
        default:
            return "#0078d4";
        }
    }

    private static bool bool_member (Json.Object o, string name, bool fallback) {
        if (!o.has_member (name) || o.get_member (name) == null || o.get_member (name).is_null ())
            return fallback;
        return o.get_boolean_member (name);
    }

    private static string calendar_prefer () {
        return "outlook.timezone=\"%s\"".printf (outlook_timezone ());
    }

    private static string outlook_timezone () {
        var id = new DateTime.now_local ().get_timezone ().get_identifier ();
        switch (id) {
        case "Europe/Rome":
        case "Europe/Berlin":
        case "Europe/Amsterdam":
        case "Europe/Vienna":
        case "Europe/Zurich":
        case "Europe/Stockholm":
        case "Europe/Oslo":
        case "Europe/Copenhagen":
        case "Europe/Paris":
        case "Europe/Madrid":
        case "Europe/Brussels":
        case "Europe/Warsaw":
            return "W. Europe Standard Time";
        case "Europe/London":
        case "Europe/Dublin":
            return "GMT Standard Time";
        case "America/New_York":
            return "Eastern Standard Time";
        case "America/Chicago":
            return "Central Standard Time";
        case "America/Denver":
            return "Mountain Standard Time";
        case "America/Los_Angeles":
            return "Pacific Standard Time";
        default:
            return "UTC";
        }
    }

    private static BookContact? gal_contact_from_json (Json.Object o) {
        var mail = (string_member_or_null (o, "mail") ?? "").strip ();
        var upn = (string_member_or_null (o, "userPrincipalName") ?? "").strip ();
        var email = mail;
        if (email.length == 0 && !upn.down ().contains ("#ext#"))
            email = upn;
        if (email.index_of_char ('@') <= 0)
            return null;
        var contact = new BookContact () {
            id = string_member_or_null (o, "id") ?? "",
            name = (string_member_or_null (o, "displayName") ?? "").strip (),
            given_name = (string_member_or_null (o, "givenName") ?? "").strip (),
            surname = (string_member_or_null (o, "surname") ?? "").strip (),
            email = email,
        };
        contact.split_name_if_needed ();
        if (contact.name.length == 0)
            contact.join_name ();
        if (contact.name.length == 0)
            contact.name = email;
        return contact;
    }

    private static BookContact? book_contact_from_json (Json.Object o) {
        var contact = new BookContact () {
            id = string_member_or_null (o, "id") ?? "",
            name = (string_member_or_null (o, "displayName") ?? "").strip (),
            given_name = (string_member_or_null (o, "givenName") ?? "").strip (),
            surname = (string_member_or_null (o, "surname") ?? "").strip (),
            company = (string_member_or_null (o, "companyName") ?? "").strip (),
            job_title = (string_member_or_null (o, "jobTitle") ?? "").strip (),
            department = (string_member_or_null (o, "department") ?? "").strip (),
            notes = (string_member_or_null (o, "personalNotes") ?? "").strip (),
            address = format_postal_address (o, "businessAddress"),
        };
        read_contact_channels (contact, o);
        read_categories (contact, o);
        contact.split_name_if_needed ();
        if (contact.name.length == 0)
            contact.join_name ();
        if (contact.name.length == 0 && contact.email.length == 0
            && contact.phone.length == 0 && contact.company.length == 0)
            return null;
        if (contact.name.length == 0)
            contact.name = contact.email.length > 0 ? contact.email : contact.phone;
        return contact;
    }

    private static void read_contact_channels (BookContact contact, Json.Object o) {
        var emails = new GenericArray<string> ();
        if (o.has_member ("emailAddresses")
            && o.get_member ("emailAddresses") != null
            && !o.get_member ("emailAddresses").is_null ()) {
            foreach (var en in o.get_array_member ("emailAddresses").get_elements ()) {
                if (en.get_node_type () != Json.NodeType.OBJECT)
                    continue;
                var addr = (string_member_or_null (en.get_object (), "address") ?? "").strip ();
                if (addr.length > 0)
                    emails.add (addr);
            }
        }
        if (emails.length > 0)
            contact.email = emails[0];
        for (uint i = 1; i < emails.length; i++)
            contact.add_detail ("email", emails[i]);

        var phones = new GenericArray<string> ();
        var mobile = (string_member_or_null (o, "mobilePhone") ?? "").strip ();
        if (mobile.length > 0)
            phones.add (mobile);
        append_phone_array (phones, o, "businessPhones");
        append_phone_array (phones, o, "homePhones");
        if (phones.length > 0)
            contact.phone = phones[0];
        for (uint i = 1; i < phones.length; i++)
            contact.add_detail ("phone", phones[i]);
    }

    private static void read_categories (BookContact contact, Json.Object o) {
        if (!o.has_member ("categories") || o.get_member ("categories") == null
            || o.get_member ("categories").is_null ())
            return;
        if (o.get_member ("categories").get_node_type () != Json.NodeType.ARRAY)
            return;
        foreach (var node in o.get_array_member ("categories").get_elements ()) {
            if (node.get_node_type () != Json.NodeType.VALUE)
                continue;
            contact.add_category (node.get_string () ?? "");
        }
    }

    private static void append_phone_array (GenericArray<string> into, Json.Object o, string name) {
        if (!o.has_member (name) || o.get_member (name) == null || o.get_member (name).is_null ())
            return;
        if (o.get_member (name).get_node_type () != Json.NodeType.ARRAY)
            return;
        foreach (var node in o.get_array_member (name).get_elements ()) {
            if (node.get_node_type () != Json.NodeType.VALUE)
                continue;
            var text = (node.get_string () ?? "").strip ();
            if (text.length == 0)
                continue;
            var known = false;
            for (uint i = 0; i < into.length; i++) {
                if (into[i] == text) {
                    known = true;
                    break;
                }
            }
            if (!known)
                into.add (text);
        }
    }

    /**
     * Create or update one personal contact. folder_id empty uses the
     * default Contacts folder. An empty id creates; otherwise PATCH.
     */
    public BookContact save_book_contact_sync (
        string folder_id,
        BookContact contact,
        Cancellable? cancellable = null
    ) throws GLib.Error {
        var json = book_contact_to_json (contact);
        if (contact.id.length == 0) {
            string url;
            if (folder_id.length == 0)
                url = "https://graph.microsoft.com/v1.0/me/contacts";
            else
                url = "https://graph.microsoft.com/v1.0/me/contactFolders/%s/contacts".printf (
                    Uri.escape_string (folder_id, null, false)
                );
            var created = post_json_object_sync (url, json, cancellable);
            return book_contact_from_json (created) ?? contact;
        }
        var url = "https://graph.microsoft.com/v1.0/me/contacts/%s".printf (
            Uri.escape_string (contact.id, null, false)
        );
        patch_json_sync (url, json, cancellable);
        return contact;
    }

    public void delete_book_contact_sync (
        string contact_id,
        Cancellable? cancellable = null
    ) throws GLib.Error {
        var url = "https://graph.microsoft.com/v1.0/me/contacts/%s".printf (
            Uri.escape_string (contact_id, null, false)
        );
        request_json_sync ("DELETE", url, null, cancellable);
    }

    /** A contact's picture (Contacts.ReadWrite): the image as it is. */
    public void set_contact_photo_sync (
        string contact_id,
        Bytes image,
        string mime,
        Cancellable? cancellable = null
    ) throws GLib.Error {
        var url = "https://graph.microsoft.com/v1.0/me/contacts/%s/photo/$value".printf (
            Uri.escape_string (contact_id, null, false));
        var msg = new Soup.Message ("PUT", url);
        msg.request_headers.append ("Authorization", "Bearer " + this.access_token);
        msg.set_request_body_from_bytes (mime, image);
        Bytes? bytes = null;
        Error? err = null;
        var loop = new MainLoop ();
        this.session.send_and_read_async.begin (msg, Priority.DEFAULT, cancellable, (obj, res) => {
            try {
                bytes = this.session.send_and_read_async.end (res);
            } catch (Error e) {
                err = e;
            }
            loop.quit ();
        });
        loop.run ();
        if (err != null)
            throw new ApiError.HTTP ("Graph photo PUT failed: %s".printf (err.message));
        if (msg.status_code < 200 || msg.status_code >= 300) {
            var detail = bytes != null ? bytes_to_utf8 (bytes.get_data ()) : "";
            throw new ApiError.HTTP ("Graph photo PUT HTTP %u: %s".printf (msg.status_code,
                detail.length > 300 ? detail.substring (0, 300) : detail));
        }
    }

    /**
     * Contact pictures, twenty per $batch call. The table holds an answer
     * for each contact Outlook settled: the picture bytes, or empty bytes
     * when it has none. Throttled or failed ones are left out (try later).
     */
    public HashTable<string, Bytes> fetch_contact_photos_sync (
        string folder_id,
        string[] ids,
        Cancellable? cancellable = null
    ) throws GLib.Error {
        var result = new HashTable<string, Bytes> (str_hash, str_equal);
        var base_path = folder_id.length == 0
            ? "/me/contacts/"
            : "/me/contactFolders/%s/contacts/".printf (Uri.escape_string (folder_id, null, false));
        for (int start = 0; start < ids.length; start += 20) {
            if (cancellable != null && cancellable.is_cancelled ())
                throw new IOError.CANCELLED ("cancelled");
            var requests = new Json.Array ();
            for (int i = start; i < ids.length && i < start + 20; i++) {
                var r = new Json.Object ();
                r.set_string_member ("id", i.to_string ());
                r.set_string_member ("method", "GET");
                r.set_string_member ("url", base_path + Uri.escape_string (ids[i], null, false) + "/photo/$value");
                requests.add_object_element (r);
            }
            var body = new Json.Object ();
            body.set_array_member ("requests", requests);
            var root = new Json.Node (Json.NodeType.OBJECT);
            root.set_object (body);
            var generator = new Json.Generator ();
            generator.set_root (root);
            var reply = post_json_object_sync (
                "https://graph.microsoft.com/v1.0/$batch", generator.to_data (null), cancellable);
            if (!reply.has_member ("responses"))
                continue;
            foreach (var node in reply.get_array_member ("responses").get_elements ()) {
                if (node.get_node_type () != Json.NodeType.OBJECT)
                    continue;
                var o = node.get_object ();
                int index = int.parse (string_member_or_null (o, "id") ?? "-1");
                if (index < 0 || index >= ids.length)
                    continue;
                var status = o.has_member ("status") ? o.get_int_member ("status") : 0;
                if (status == 404) {
                    result.set (ids[index], new Bytes (new uint8[0]));
                    continue;
                }
                if (status != 200 || !o.has_member ("body"))
                    continue;
                /* Binary answers come base64 inside the batch JSON. */
                var text = o.get_member ("body").get_node_type () == Json.NodeType.VALUE
                    ? o.get_string_member ("body") : null;
                if (text == null || text.length == 0)
                    continue;
                result.set (ids[index], new Bytes.take (Base64.decode (text)));
            }
        }
        return result;
    }

    private static Json.Object email_json (string address, string name) {
        var eo = new Json.Object ();
        eo.set_string_member ("address", address);
        if (name.length > 0)
            eo.set_string_member ("name", name);
        return eo;
    }

    private static string book_contact_to_json (BookContact contact) {
        var obj = new Json.Object ();
        contact.split_name_if_needed ();
        contact.join_name ();
        var name = contact.name.strip ();
        obj.set_string_member ("displayName", name);
        obj.set_string_member ("givenName", contact.given_name.strip ());
        obj.set_string_member ("surname", contact.surname.strip ());
        obj.set_string_member ("companyName", contact.company.strip ());
        obj.set_string_member ("jobTitle", contact.job_title.strip ());
        obj.set_string_member ("department", contact.department.strip ());
        obj.set_string_member ("personalNotes", contact.notes.strip ());
        obj.set_string_member ("mobilePhone", contact.phone.strip ());
        var emails = new Json.Array ();
        if (contact.email.strip ().length > 0)
            emails.add_object_element (email_json (contact.email.strip (), name));
        var phones = new Json.Array ();
        if (contact.details != null) {
            for (uint i = 0; i < contact.details.length; i++) {
                var detail = contact.details[i];
                var value = detail.value.strip ();
                if (value.length == 0)
                    continue;
                if (detail.label == "email")
                    emails.add_object_element (email_json (value, name));
                else if (detail.label == "phone")
                    phones.add_string_element (value);
            }
        }
        obj.set_array_member ("emailAddresses", emails);
        obj.set_array_member ("businessPhones", phones);
        var categories = new Json.Array ();
        for (uint i = 0; i < contact.categories.length; i++) {
            var tag = contact.categories[i].strip ();
            if (tag.length > 0)
                categories.add_string_element (tag);
        }
        obj.set_array_member ("categories", categories);
        if (contact.address.strip ().length > 0) {
            var postal = new Json.Object ();
            postal.set_string_member ("street", contact.address.strip ());
            obj.set_object_member ("businessAddress", postal);
        }
        var node = new Json.Node (Json.NodeType.OBJECT);
        node.set_object (obj);
        var gen = new Json.Generator ();
        gen.set_root (node);
        return gen.to_data (null);
    }

    private static string format_postal_address (Json.Object o, string member) {
        if (!o.has_member (member) || o.get_member (member) == null || o.get_member (member).is_null ())
            return "";
        if (o.get_member (member).get_node_type () != Json.NodeType.OBJECT)
            return "";
        var postal = o.get_object_member (member);
        string[] keys = { "street", "city", "state", "postalCode", "countryOrRegion" };
        var parts = new GenericArray<string> ();
        foreach (var key in keys) {
            var value = (string_member_or_null (postal, key) ?? "").strip ();
            if (value.length > 0)
                parts.add (value);
        }
        if (parts.length == 0)
            return "";
        var joined = new StringBuilder ();
        for (uint i = 0; i < parts.length; i++) {
            if (i > 0)
                joined.append (", ");
            joined.append (parts[i]);
        }
        return joined.str;
    }

    private static string first_contact_email (Json.Object o) {
        if (!o.has_member ("emailAddresses")
            || o.get_member ("emailAddresses") == null
            || o.get_member ("emailAddresses").is_null ())
            return "";
        foreach (var en in o.get_array_member ("emailAddresses").get_elements ()) {
            if (en.get_node_type () != Json.NodeType.OBJECT)
                continue;
            var addr = string_member_or_null (en.get_object (), "address");
            if (addr != null && addr.strip ().length > 0)
                return addr.strip ();
        }
        return "";
    }

    private static string first_json_string (Json.Object o, string name) {
        if (!o.has_member (name) || o.get_member (name) == null || o.get_member (name).is_null ())
            return "";
        if (o.get_member (name).get_node_type () != Json.NodeType.ARRAY)
            return "";
        foreach (var node in o.get_array_member (name).get_elements ()) {
            if (node.get_node_type () != Json.NodeType.VALUE)
                continue;
            var text = node.get_string ();
            if (text != null && text.strip ().length > 0)
                return text.strip ();
        }
        return "";
    }

    /**
     * All mailbox addresses from /me/contacts (paginated). Used to exclude
     * address-book hits from the “recent addresses” collected list.
     */
    public void collect_contact_emails_sync (
        HashTable<string, uint8> into,
        Cancellable? cancellable = null
    ) throws GLib.Error {
        string? url = "https://graph.microsoft.com/v1.0/me/contacts"
            + "?$top=100&$select=emailAddresses";
        while (url != null) {
            if (cancellable != null && cancellable.is_cancelled ())
                throw new IOError.CANCELLED ("cancelled");
            var obj = get_json_sync (url, cancellable);
            if (obj.has_member ("value")) {
                foreach (var node in obj.get_array_member ("value").get_elements ()) {
                    var o = node.get_object ();
                    if (!o.has_member ("emailAddresses")
                        || o.get_member ("emailAddresses") == null
                        || o.get_member ("emailAddresses").is_null ())
                        continue;
                    foreach (var en in o.get_array_member ("emailAddresses").get_elements ()) {
                        var eo = en.get_object ();
                        var addr = string_member_or_null (eo, "address");
                        if (addr == null || addr.index_of_char ('@') <= 0)
                            continue;
                        var key = addr.strip ().down ();
                        if (key.length > 0)
                            into.set (key, 1);
                    }
                }
            }
            url = obj.has_member ("@odata.nextLink")
                ? obj.get_string_member ("@odata.nextLink") : null;
        }
    }

    /**
     * Org directory (GAL) via /users — mail + UPN. Needs User.ReadBasic.All
     * (admin consent). Used with contacts to prune collected “recent” rows.
     */
    public void collect_gal_emails_sync (
        HashTable<string, uint8> into,
        Cancellable? cancellable = null
    ) throws GLib.Error {
        string? url = "https://graph.microsoft.com/v1.0/users"
            + "?$top=100&$select=mail,userPrincipalName";
        while (url != null) {
            if (cancellable != null && cancellable.is_cancelled ())
                throw new IOError.CANCELLED ("cancelled");
            var obj = get_json_sync (url, cancellable);
            if (obj.has_member ("value")) {
                foreach (var node in obj.get_array_member ("value").get_elements ()) {
                    var o = node.get_object ();
                    add_directory_email (into, string_member_or_null (o, "mail"));
                    add_directory_email (into, string_member_or_null (o, "userPrincipalName"));
                }
            }
            url = obj.has_member ("@odata.nextLink")
                ? obj.get_string_member ("@odata.nextLink") : null;
        }
    }

    private static void add_directory_email (HashTable<string, uint8> into, string? raw) {
        if (raw == null || raw.length == 0)
            return;
        var key = raw.strip ().down ();
        if (key.index_of_char ('@') <= 0)
            return;
        /* Skip typical guest UPN noise without a usable SMTP mailbox. */
        if (key.contains ("#ext#"))
            return;
        into.set (key, 1);
    }

    private static void append_contact_emails (
        GenericArray<PersonHit> hits,
        Json.Object o
    ) {
        var name = string_member_or_null (o, "displayName") ?? "";
        if (!o.has_member ("emailAddresses")
            || o.get_member ("emailAddresses") == null
            || o.get_member ("emailAddresses").is_null ())
            return;
        foreach (var en in o.get_array_member ("emailAddresses").get_elements ()) {
            var eo = en.get_object ();
            var addr = string_member_or_null (eo, "address");
            if (addr == null || addr.index_of_char ('@') <= 0)
                continue;
            hits.add (new PersonHit () {
                name = name,
                email = addr,
            });
        }
    }

    private static string escape_odata_string (string raw) {
        return raw.replace ("'", "''");
    }

    private void fetch_child_folders_sync (
        GenericArray<FolderInfo> list,
        HashTable<string, uint8> seen,
        string parent_id,
        Cancellable? cancellable
    ) throws GLib.Error {
        string? url = "https://graph.microsoft.com/v1.0/me/mailFolders/%s/childFolders?$top=100&$select=id,displayName,parentFolderId,totalItemCount,unreadItemCount,childFolderCount"
            .printf (Uri.escape_string (parent_id, null, false));
        while (url != null) {
            var obj = get_json_sync (url, cancellable);
            if (obj.has_member ("value")) {
                foreach (var node in obj.get_array_member ("value").get_elements ()) {
                    append_folder_tree (list, seen, node.get_object (), parent_id);
                }
            }
            url = obj.has_member ("@odata.nextLink")
                ? obj.get_string_member ("@odata.nextLink") : null;
        }
    }

    private static void append_folder_tree (
        GenericArray<FolderInfo> list,
        HashTable<string, uint8> seen,
        Json.Object o,
        string? parent_override
    ) {
        var info = folder_from_object (o, parent_override);
        if (!seen.contains (info.id)) {
            seen.set (info.id, 1);
            list.add (info);
        }
        if (!o.has_member ("childFolders"))
            return;
        var children = o.get_member ("childFolders");
        if (children == null || children.is_null ())
            return;
        if (children.get_node_type () != Json.NodeType.ARRAY)
            return;
        foreach (var node in children.get_array ().get_elements ()) {
            append_folder_tree (list, seen, node.get_object (), info.id);
        }
    }

    internal static FolderInfo folder_from_object (Json.Object o, string? parent_override) {
        string? parent = parent_override;
        if (parent == null && o.has_member ("parentFolderId")
            && o.get_member ("parentFolderId") != null
            && !o.get_member ("parentFolderId").is_null ())
            parent = o.get_string_member ("parentFolderId");
        return new FolderInfo () {
            id = o.get_string_member ("id"),
            display_name = o.has_member ("displayName")
                ? o.get_string_member ("displayName") : _("Folder"),
            parent_id = parent,
            total_item_count = o.has_member ("totalItemCount")
                ? o.get_int_member ("totalItemCount") : 0,
            unread_item_count = o.has_member ("unreadItemCount")
                ? o.get_int_member ("unreadItemCount") : 0,
            child_folder_count = o.has_member ("childFolderCount")
                ? o.get_int_member ("childFolderCount") : 0,
        };
    }

    /**
     * @param max_pages 1 = tip (newest page only); higher follows @odata.nextLink
     * @param more true if Graph still has a next page after stopping
     * @param resume_url @odata.nextLink from a prior chunk (null = folder head)
     * @param next_url nextLink to resume later when @more is true
     */
    public GenericArray<MessageHeader> list_folder_headers_sync (
        string folder_id,
        uint top = 50,
        uint max_pages = 1,
        out bool more = null,
        string? resume_url = null,
        out string? next_url = null,
        Cancellable? cancellable = null
    ) throws GLib.Error {
        more = false;
        next_url = null;
        if (max_pages == 0)
            max_pages = 1;
        var list = new GenericArray<MessageHeader> ();
        string? url = resume_url;
        if (url == null || url.length == 0) {
            url = "https://graph.microsoft.com/v1.0/me/mailFolders/%s/messages?$top=%u&$orderby=receivedDateTime%%20desc&$select=id,subject,from,toRecipients,receivedDateTime,isRead,flag,hasAttachments,internetMessageId,conversationId,bodyPreview"
                .printf (Uri.escape_string (folder_id, null, false), top);
        }
        uint pages = 0;
        while (url != null && pages < max_pages) {
            if (cancellable != null && cancellable.is_cancelled ()) {
                more = true;
                next_url = url;
                break;
            }
            var obj = get_json_sync (url, cancellable);
            pages++;
            if (obj.has_member ("value")) {
                foreach (var node in obj.get_array_member ("value").get_elements ())
                    list.add (header_from_object (node.get_object ()));
            }
            if (obj.has_member ("@odata.nextLink")) {
                url = obj.get_string_member ("@odata.nextLink");
                more = true;
                next_url = url;
            } else {
                url = null;
                more = false;
                next_url = null;
            }
        }
        if (url == null) {
            more = false;
            next_url = null;
        }
        return list;
    }

    /**
     * Newest or oldest message still in the folder (one row).
     * Online-archive retention removes the oldest mail; the oldest
     * receivedDateTime still on the server is the tail cut.
     */
    public bool folder_edge_message_sync (
        string folder_id,
        bool oldest,
        out string id,
        out string? received,
        Cancellable? cancellable = null
    ) throws GLib.Error {
        id = "";
        received = null;
        var url = ("https://graph.microsoft.com/v1.0/me/mailFolders/%s/messages"
            + "?$top=1&$orderby=receivedDateTime%%20%s&$select=id,receivedDateTime").printf (
            Uri.escape_string (folder_id, null, false),
            oldest ? "asc" : "desc"
        );
        var obj = get_json_sync (url, cancellable);
        if (!obj.has_member ("value"))
            return false;
        foreach (var node in obj.get_array_member ("value").get_elements ()) {
            var row = node.get_object ();
            if (row == null || !row.has_member ("id") || row.get_member ("id").is_null ())
                return false;
            id = row.get_string_member ("id") ?? "";
            if (row.has_member ("receivedDateTime")
                && !row.get_member ("receivedDateTime").is_null ())
                received = row.get_string_member ("receivedDateTime");
            return id.length > 0;
        }
        return false;
    }

    /**
     * Message delta for one folder. @resume_url is a prior @odata.nextLink /
     * @odata.deltaLink, or null to start a new round.
     * Upserts go in the returned array; @removed ids in @removed_ids.
     * When the round finishes, @delta_complete is true and @next_url is the
     * new @odata.deltaLink to persist.
     */
    public GenericArray<MessageHeader> list_folder_headers_delta_sync (
        string folder_id,
        uint top = 50,
        uint max_pages = 1,
        out bool more = null,
        string? resume_url = null,
        out string? next_url = null,
        out bool delta_complete = null,
        out GenericArray<string> removed_ids = null,
        Cancellable? cancellable = null
    ) throws GLib.Error {
        more = false;
        next_url = null;
        delta_complete = false;
        removed_ids = new GenericArray<string> ();
        if (max_pages == 0)
            max_pages = 1;
        var list = new GenericArray<MessageHeader> ();
        string? url = resume_url;
        if (url == null || url.length == 0) {
            /* No $orderby. On a large folder Graph answers the ordered delta
             * with a deltaLink after the first page, and the rest of the
             * mailbox is never enumerated. Letter sorts the list itself. */
            url = ("https://graph.microsoft.com/v1.0/me/mailFolders/%s/messages/delta"
                + "?$top=%u"
                + "&$select=id,subject,from,toRecipients,receivedDateTime,isRead,flag,"
                + "hasAttachments,internetMessageId,conversationId,bodyPreview").printf (
                Uri.escape_string (folder_id, null, false),
                top
            );
        }
        uint pages = 0;
        while (url != null && pages < max_pages) {
            if (cancellable != null && cancellable.is_cancelled ()) {
                more = true;
                next_url = url;
                delta_complete = false;
                break;
            }
            var obj = get_json_sync (url, cancellable);
            pages++;
            if (obj.has_member ("value")) {
                foreach (var node in obj.get_array_member ("value").get_elements ()) {
                    var o = node.get_object ();
                    var id = string_member_or_null (o, "id");
                    if (id == null || id.length == 0)
                        continue;
                    if (o.has_member ("@removed")
                        && o.get_member ("@removed") != null
                        && !o.get_member ("@removed").is_null ()) {
                        removed_ids.add (id);
                        continue;
                    }
                    list.add (header_from_object (o));
                }
            }
            if (obj.has_member ("@odata.nextLink")) {
                url = obj.get_string_member ("@odata.nextLink");
                more = true;
                next_url = url;
                delta_complete = false;
            } else if (obj.has_member ("@odata.deltaLink")) {
                url = null;
                more = false;
                next_url = obj.get_string_member ("@odata.deltaLink");
                delta_complete = true;
            } else {
                url = null;
                more = false;
                next_url = null;
                delta_complete = false;
            }
        }
        if (url == null && !delta_complete) {
            more = false;
        }
        return list;
    }

    internal static MessageHeader header_from_object (Json.Object o) {
        bool flagged = false;
        if (o.has_member ("flag") && o.get_member ("flag") != null
            && !o.get_member ("flag").is_null ()) {
            var flag = o.get_object_member ("flag");
            if (flag.has_member ("flagStatus")) {
                var st = flag.get_string_member ("flagStatus") ?? "";
                flagged = st.down () == "flagged";
            }
        }
        uint present = HeaderField.PARSED;
        if (json_member_present (o, "subject"))
            present |= HeaderField.SUBJECT;
        if (json_member_present (o, "from"))
            present |= HeaderField.FROM;
        if (json_member_present (o, "toRecipients"))
            present |= HeaderField.TO;
        if (json_member_present (o, "receivedDateTime"))
            present |= HeaderField.DATE;
        if (json_member_present (o, "isRead"))
            present |= HeaderField.SEEN;
        if (json_member_present (o, "flag"))
            present |= HeaderField.FLAGGED;
        if (json_member_present (o, "hasAttachments"))
            present |= HeaderField.ATTACH;
        if (json_member_present (o, "bodyPreview"))
            present |= HeaderField.PREVIEW;
        if (json_member_present (o, "internetMessageId"))
            present |= HeaderField.MSGID;
        if (json_member_present (o, "conversationId"))
            present |= HeaderField.CONVERSATION;
        return new MessageHeader () {
            id = o.get_string_member ("id"),
            subject = string_member_or_null (o, "subject"),
            from = format_recipient (o, "from"),
            to = format_recipients_array (o, "toRecipients"),
            received = string_member_or_null (o, "receivedDateTime"),
            seen = o.has_member ("isRead") && o.get_boolean_member ("isRead"),
            flagged = flagged,
            has_attachment = o.has_member ("hasAttachments")
                && o.get_boolean_member ("hasAttachments"),
            internet_message_id = string_member_or_null (o, "internetMessageId"),
            conversation_id = string_member_or_null (o, "conversationId"),
            preview = string_member_or_null (o, "bodyPreview"),
            present = present,
        };
    }

    private static bool json_member_present (Json.Object o, string name) {
        return o.has_member (name)
            && o.get_member (name) != null
            && !o.get_member (name).is_null ();
    }

    public void set_message_read_sync (
        string message_id,
        bool seen,
        Cancellable? cancellable = null
    ) throws GLib.Error {
        var body = "{\"isRead\":%s}".printf (seen ? "true" : "false");
        patch_json_sync (
            "https://graph.microsoft.com/v1.0/me/messages/%s".printf (
                Uri.escape_string (message_id, null, false)
            ),
            body,
            cancellable
        );
    }

    public void set_message_flagged_sync (
        string message_id,
        bool flagged,
        Cancellable? cancellable = null
    ) throws GLib.Error {
        var status = flagged ? "flagged" : "notFlagged";
        var body = "{\"flag\":{\"flagStatus\":\"%s\"}}".printf (status);
        patch_json_sync (
            "https://graph.microsoft.com/v1.0/me/messages/%s".printf (
                Uri.escape_string (message_id, null, false)
            ),
            body,
            cancellable
        );
    }

    public void move_message_sync (
        string message_id,
        string destination_folder_id,
        Cancellable? cancellable = null
    ) throws GLib.Error {
        var body = "{\"destinationId\":\"%s\"}".printf (
            escape_json_string (destination_folder_id)
        );
        post_json_sync (
            "https://graph.microsoft.com/v1.0/me/messages/%s/move".printf (
                Uri.escape_string (message_id, null, false)
            ),
            body,
            cancellable
        );
    }

    public void copy_message_sync (
        string message_id,
        string destination_folder_id,
        Cancellable? cancellable = null
    ) throws GLib.Error {
        var body = "{\"destinationId\":\"%s\"}".printf (
            escape_json_string (destination_folder_id)
        );
        post_json_sync (
            "https://graph.microsoft.com/v1.0/me/messages/%s/copy".printf (
                Uri.escape_string (message_id, null, false)
            ),
            body,
            cancellable
        );
    }

    /** All message ids in a folder (paged). Used by Empty Folder. */
    public GenericArray<string> list_folder_message_ids_sync (
        string folder_id,
        Cancellable? cancellable = null
    ) throws GLib.Error {
        var ids = new GenericArray<string> ();
        string? url = "https://graph.microsoft.com/v1.0/me/mailFolders/%s/messages?$select=id&$top=100"
            .printf (Uri.escape_string (folder_id, null, false));
        while (url != null) {
            if (cancellable != null && cancellable.is_cancelled ())
                throw new IOError.CANCELLED ("Cancelled");
            var obj = get_json_sync (url, cancellable);
            if (obj.has_member ("value")) {
                foreach (var node in obj.get_array_member ("value").get_elements ()) {
                    var o = node.get_object ();
                    if (o.has_member ("id")) {
                        var id = o.get_string_member ("id");
                        if (id != null && id.length > 0)
                            ids.add (id);
                    }
                }
            }
            url = obj.has_member ("@odata.nextLink")
                ? obj.get_string_member ("@odata.nextLink") : null;
        }
        return ids;
    }

    public void permanent_delete_message_sync (
        string message_id,
        Cancellable? cancellable = null
    ) throws GLib.Error {
        request_json_sync (
            "POST",
            "https://graph.microsoft.com/v1.0/me/messages/%s/permanentDelete".printf (
                Uri.escape_string (message_id, null, false)
            ),
            null,
            cancellable
        );
    }

    public void delete_message_sync (
        string message_id,
        Cancellable? cancellable = null
    ) throws GLib.Error {
        request_json_sync (
            "DELETE",
            "https://graph.microsoft.com/v1.0/me/messages/%s".printf (
                Uri.escape_string (message_id, null, false)
            ),
            null,
            cancellable
        );
    }

    /** POST /me/sendMail — 202 Accepted, empty body. */
    public void send_mail_sync (string json_body, Cancellable? cancellable = null) throws GLib.Error {
        request_json_sync (
            "POST",
            "https://graph.microsoft.com/v1.0/me/sendMail",
            json_body,
            cancellable
        );
    }

    public void reply_message_sync (
        string message_id,
        string json_body,
        Cancellable? cancellable = null
    ) throws GLib.Error {
        request_json_sync (
            "POST",
            "https://graph.microsoft.com/v1.0/me/messages/%s/reply".printf (
                Uri.escape_string (message_id, null, false)
            ),
            json_body,
            cancellable
        );
    }

    public void forward_message_sync (
        string message_id,
        string json_body,
        Cancellable? cancellable = null
    ) throws GLib.Error {
        request_json_sync (
            "POST",
            "https://graph.microsoft.com/v1.0/me/messages/%s/forward".printf (
                Uri.escape_string (message_id, null, false)
            ),
            json_body,
            cancellable
        );
    }

    /** POST /me/messages → draft; returns Graph message id. */
    public string create_draft_sync (
        string json_body,
        Cancellable? cancellable = null
    ) throws GLib.Error {
        var obj = post_json_object_sync (
            "https://graph.microsoft.com/v1.0/me/messages",
            json_body,
            cancellable
        );
        if (!obj.has_member ("id"))
            throw new ApiError.JSON ("Graph create draft: missing id");
        var id = obj.get_string_member ("id");
        if (id == null || id.length == 0)
            throw new ApiError.JSON ("Graph create draft: empty id");
        return id;
    }

    public void update_message_sync (
        string message_id,
        string json_body,
        Cancellable? cancellable = null
    ) throws GLib.Error {
        patch_json_sync (
            "https://graph.microsoft.com/v1.0/me/messages/%s".printf (
                Uri.escape_string (message_id, null, false)
            ),
            json_body,
            cancellable
        );
    }

    public static string escape_json_string (string s) {
        return s.replace ("\\", "\\\\").replace ("\"", "\\\"").replace ("\n", "\\n")
            .replace ("\r", "\\r").replace ("\t", "\\t");
    }

    public MessageBody fetch_message_body_sync (
        string message_id,
        Cancellable? cancellable = null
    ) throws GLib.Error {
        var path = "/v1.0/me/messages/%s?$select=id,subject,from,toRecipients,ccRecipients,receivedDateTime,body,internetMessageId,conversationId"
            .printf (Uri.escape_string (message_id, null, false));
        var o = get_json_sync ("https://graph.microsoft.com" + path, cancellable);
        string content_type = "text";
        string content = "";
        if (o.has_member ("body") && o.get_member ("body") != null
            && !o.get_member ("body").is_null ()) {
            var body = o.get_object_member ("body");
            if (body.has_member ("contentType"))
                content_type = body.get_string_member ("contentType") ?? "text";
            if (body.has_member ("content"))
                content = body.get_string_member ("content") ?? "";
        }
        return new MessageBody () {
            id = o.get_string_member ("id"),
            subject = string_member_or_null (o, "subject"),
            from = format_recipient (o, "from"),
            to = format_recipients_array (o, "toRecipients"),
            cc = format_recipients_array (o, "ccRecipients"),
            received = string_member_or_null (o, "receivedDateTime"),
            content_type = content_type,
            content = content,
            internet_message_id = string_member_or_null (o, "internetMessageId"),
            conversation_id = string_member_or_null (o, "conversationId"),
            odata_type = string_member_or_null (o, "@odata.type"),
        };
    }

    public static bool is_meeting_message (string? odata_type) {
        return odata_type != null && odata_type.down ().contains ("eventmessage");
    }

    /**
     * Meeting mail: what kind (request, cancellation, answer) and the
     * calendar event behind it. Outlook mail carries no iCalendar part in
     * Graph, so the invitation comes from here. False for other mail.
     */
    public bool fetch_meeting_sync (
        string message_id,
        out string meeting_type,
        out GraphEvent? event,
        bool probe = false,
        Cancellable? cancellable = null
    ) throws GLib.Error {
        meeting_type = "";
        event = null;
        var base_url = "https://graph.microsoft.com/v1.0/me/messages/%s".printf (
            Uri.escape_string (message_id, null, false));
        /* Cached mail of unknown kind: a cheap look at its type first. */
        if (probe) {
            var head = get_json_sync (base_url + "?$select=id", cancellable);
            if (!is_meeting_message (string_member_or_null (head, "@odata.type")))
                return false;
        }
        /* Graph's documented way to the event behind meeting mail. No
         * $select on the message: meetingMessageType lives on the subtype. */
        var url = base_url + "?$expand=%s".printf (
            Uri.escape_string ("microsoft.graph.eventMessage/event($select=id,subject,start,end,isAllDay,location,organizer,isOrganizer,responseStatus,iCalUId,type,seriesMasterId,isCancelled)", null, false)
        );
        var o = get_json_sync_prefer (url, calendar_prefer (), cancellable);
        var odata = (string_member_or_null (o, "@odata.type") ?? "").down ();
        meeting_type = string_member_or_null (o, "meetingMessageType") ?? "";
        if (meeting_type.length == 0 || meeting_type == "none") {
            if (odata.has_suffix ("eventmessagerequest"))
                meeting_type = "meetingRequest";
            else if (odata.has_suffix ("eventmessageresponse")) {
                switch (string_member_or_null (o, "responseType") ?? "") {
                case "accepted":
                    meeting_type = "meetingAccepted";
                    break;
                case "tentativelyAccepted":
                    meeting_type = "meetingTentativelyAccepted";
                    break;
                case "declined":
                    meeting_type = "meetingDeclined";
                    break;
                }
            }
        }
        if (o.has_member ("event") && o.get_member ("event").get_node_type () == Json.NodeType.OBJECT) {
            var raw = o.get_object_member ("event");
            event = graph_event_from_json (raw, "", true);
            if (event != null && (string_member_or_null (raw, "type") ?? "") == "seriesMaster")
                event.series_id = event.id;
            int64 from = 0, to = 0;
            if (event != null && proposed_slot (o, out from, out to)) {
                event.proposed_start = from;
                event.proposed_end = to;
            }
        }
        return meeting_type.length > 0 && meeting_type != "none";
    }

    /** Draft in the same Outlook conversation as @message_id (preserves conversationId). */
    public string create_forward_draft_sync (
        string message_id,
        Cancellable? cancellable = null
    ) throws GLib.Error {
        return create_reply_like_draft_sync (message_id, "createForward", cancellable);
    }

    public string create_reply_draft_sync (
        string message_id,
        bool reply_all,
        Cancellable? cancellable = null
    ) throws GLib.Error {
        return create_reply_like_draft_sync (
            message_id,
            reply_all ? "createReplyAll" : "createReply",
            cancellable
        );
    }

    private string create_reply_like_draft_sync (
        string message_id,
        string action,
        Cancellable? cancellable
    ) throws GLib.Error {
        var url = "https://graph.microsoft.com/v1.0/me/messages/%s/%s".printf (
            Uri.escape_string (message_id, null, false),
            action
        );
        var obj = post_json_object_sync (url, "{}", cancellable);
        if (!obj.has_member ("id"))
            throw new ApiError.JSON ("Graph %s: missing id".printf (action));
        var id = obj.get_string_member ("id");
        if (id == null || id.length == 0)
            throw new ApiError.JSON ("Graph %s: empty id".printf (action));
        return id;
    }

    public void send_draft_sync (
        string message_id,
        Cancellable? cancellable = null
    ) throws GLib.Error {
        post_json_sync (
            "https://graph.microsoft.com/v1.0/me/messages/%s/send".printf (
                Uri.escape_string (message_id, null, false)
            ),
            "",
            cancellable
        );
    }

    public uint count_message_attachments_sync (
        string message_id,
        Cancellable? cancellable = null
    ) throws GLib.Error {
        var url = ("https://graph.microsoft.com/v1.0/me/messages/%s/attachments"
            + "?$select=id&$top=50").printf (
            Uri.escape_string (message_id, null, false)
        );
        var obj = get_json_sync (url, cancellable);
        if (!obj.has_member ("value"))
            return 0;
        return obj.get_array_member ("value").get_length ();
    }

    /**
     * createForward attaches the original as an Outlook itemAttachment; that
     * MIME often NDRs to external recipients. Strip every attachment (item +
     * file) before we PATCH Letter's quoted HTML and optional file attachments.
     */
    public void clear_message_attachments_sync (
        string message_id,
        Cancellable? cancellable = null
    ) throws GLib.Error {
        /* A few passes — Graph may page; createForward usually has one item. */
        for (int pass = 0; pass < 5; pass++) {
            var url = ("https://graph.microsoft.com/v1.0/me/messages/%s/attachments"
                + "?$select=id&$top=50").printf (
                Uri.escape_string (message_id, null, false)
            );
            var obj = get_json_sync (url, cancellable);
            if (!obj.has_member ("value"))
                return;
            var arr = obj.get_array_member ("value");
            if (arr.get_length () == 0)
                return;
            foreach (var node in arr.get_elements ()) {
                var o = node.get_object ();
                if (!o.has_member ("id"))
                    continue;
                var att_id = o.get_string_member ("id");
                if (att_id == null || att_id.length == 0)
                    continue;
                request_json_sync (
                    "DELETE",
                    "https://graph.microsoft.com/v1.0/me/messages/%s/attachments/%s".printf (
                        Uri.escape_string (message_id, null, false),
                        Uri.escape_string (att_id, null, false)
                    ),
                    null,
                    cancellable
                );
            }
        }
    }

    public void add_file_attachment_sync (
        string message_id,
        string filename,
        string mime_type,
        Bytes data,
        Cancellable? cancellable = null,
        bool is_inline = false,
        string? content_id = null
    ) throws GLib.Error {
        unowned uint8[] raw = data.get_data ();
        var body = ("{\"@odata.type\":\"#microsoft.graph.fileAttachment\","
            + "\"name\":\"%s\",\"contentType\":\"%s\",\"contentBytes\":\"%s\"%s}").printf (
            escape_json_string (filename),
            escape_json_string (mime_type),
            Base64.encode (raw),
            inline_attachment_json (is_inline, content_id)
        );
        post_json_sync (
            "https://graph.microsoft.com/v1.0/me/messages/%s/attachments".printf (
                Uri.escape_string (message_id, null, false)
            ),
            body,
            cancellable
        );
    }

    /* Graph inline fileAttachment contentBytes max is 3 MiB; larger files need
     * createUploadSession + chunked PUT to the returned uploadUrl. */
    public const size_t INLINE_ATTACHMENT_MAX = 3 * 1024 * 1024;
    private const size_t UPLOAD_CHUNK_SIZE = 4 * 1024 * 1024;

    public void add_file_attachment_upload_session_sync (
        string message_id,
        string filename,
        string mime_type,
        Bytes data,
        Cancellable? cancellable = null,
        bool is_inline = false,
        string? content_id = null
    ) throws GLib.Error {
        unowned uint8[] raw = data.get_data ();
        if (raw.length == 0)
            return;
        var meta = ("{\"AttachmentItem\":{"
            + "\"attachmentType\":\"file\","
            + "\"name\":\"%s\","
            + "\"size\":%d,"
            + "\"contentType\":\"%s\"%s}}").printf (
            escape_json_string (filename),
            raw.length,
            escape_json_string (mime_type),
            inline_attachment_json (is_inline, content_id)
        );
        var created = post_json_object_sync (
            "https://graph.microsoft.com/v1.0/me/messages/%s/attachments/createUploadSession".printf (
                Uri.escape_string (message_id, null, false)
            ),
            meta,
            cancellable
        );
        var upload_url = string_member_or_null (created, "uploadUrl");
        if (upload_url == null || upload_url.length == 0)
            throw new ApiError.JSON ("Graph createUploadSession missing uploadUrl");

        size_t offset = 0;
        while (offset < (size_t) raw.length) {
            if (cancellable != null && cancellable.is_cancelled ())
                throw new IOError.CANCELLED ("Cancelled");
            var end = size_t.min (offset + UPLOAD_CHUNK_SIZE, (size_t) raw.length);
            var slice = data.slice ((int) offset, (int) end);
            put_upload_chunk_sync (
                upload_url,
                slice,
                offset,
                end - 1,
                (size_t) raw.length,
                cancellable
            );
            offset = end;
        }
    }

    private void put_upload_chunk_sync (
        string upload_url,
        Bytes chunk,
        size_t start,
        size_t end_inclusive,
        size_t total,
        Cancellable? cancellable
    ) throws GLib.Error {
        var msg = new Soup.Message ("PUT", upload_url);
        /* uploadUrl is pre-authenticated — do not send Bearer. */
        msg.request_headers.append (
            "Content-Range",
            "bytes %llu-%llu/%llu".printf (
                (uint64) start,
                (uint64) end_inclusive,
                (uint64) total
            )
        );
        msg.set_request_body_from_bytes ("application/octet-stream", chunk);
        Bytes? bytes = null;
        Error? err = null;
        var loop = new MainLoop ();
        this.session.send_and_read_async.begin (msg, Priority.DEFAULT, cancellable, (obj, res) => {
            try {
                bytes = this.session.send_and_read_async.end (res);
            } catch (Error e) {
                err = e;
            }
            loop.quit ();
        });
        loop.run ();
        if (err != null)
            throw new ApiError.HTTP ("Graph upload PUT failed: %s".printf (err.message));
        /* 200 = final, 201 = created, 202 = more chunks expected. */
        if (msg.status_code < 200 || msg.status_code >= 300) {
            string detail = "";
            if (bytes != null)
                detail = bytes_to_utf8 (bytes.get_data ());
            throw new ApiError.HTTP (
                "Graph upload PUT HTTP %u: %s".printf (msg.status_code, detail)
            );
        }
    }

    private static string inline_attachment_json (bool is_inline, string? content_id) {
        if (!is_inline || content_id == null || content_id.length == 0)
            return "";
        return ",\"isInline\":true,\"contentId\":\"%s\"".printf (
            escape_json_string (content_id)
        );
    }

    /**
     * Split Graph attachments into reader chips vs cid: inline images.
     * List query cannot $select contentId (fileAttachment-only → 400); a
     * per-id GET fills contentId. Bytes always come from /$value.
     */
    public void fetch_message_parts_sync (
        string message_id,
        out GenericArray<Mail.Attachment> file_attachments,
        out GenericArray<Mail.InlineImage> inline_images,
        Cancellable? cancellable = null
    ) throws GLib.Error {
        file_attachments = new GenericArray<Mail.Attachment> ();
        inline_images = new GenericArray<Mail.InlineImage> ();
        /* No $select: choosing file-only fields makes Graph drop, or reject,
         * an attached mail (itemAttachment) and the whole list fails. */
        string? url = ("https://graph.microsoft.com/v1.0/me/messages/%s/attachments?$top=50").printf (
            Uri.escape_string (message_id, null, false)
        );
        var pages = 0;
        while (url != null && url.length > 0 && pages < 5) {
            pages++;
            var obj = get_json_sync (url, cancellable);
            url = string_member_or_null (obj, "@odata.nextLink");
            if (!obj.has_member ("value"))
                continue;
            foreach (var node in obj.get_array_member ("value").get_elements ()) {
            var o = node.get_object ();
            var odata_type = string_member_or_null (o, "@odata.type") ?? "";
            var att_id = string_member_or_null (o, "id");
            var name = string_member_or_null (o, "name") ?? "";
            var mime = string_member_or_null (o, "contentType") ?? "application/octet-stream";
            int64 size = o.has_member ("size") ? o.get_int_member ("size") : 0;
            if (att_id == null || att_id.length == 0)
                continue;
            /* A cloud link has no bytes we can store. */
            if (odata_type.contains ("referenceAttachment"))
                continue;

            /* Attached mails are itemAttachment / message/rfc822. /$value
             * returns their MIME; a chip is kept even if that GET fails. */
            if (odata_type.contains ("itemAttachment")
                || mime.has_prefix ("message/")
                || name.down ().has_suffix (".eml")) {
                file_attachments.add (load_item_attachment_sync (
                    message_id, att_id, name, mime, size, cancellable
                ));
                continue;
            }
            if (odata_type.length > 0 && !odata_type.contains ("fileAttachment"))
                continue;

            string? content_id = string_member_or_null (o, "contentId");
            bool is_inline = o.has_member ("isInline") && o.get_boolean_member ("isInline");
            try {
                string? fetched_id;
                bool fetched_inline;
                fetch_attachment_meta_sync (
                    message_id, att_id, out fetched_id, out fetched_inline, cancellable
                );
                if (fetched_id != null && fetched_id.length > 0)
                    content_id = fetched_id;
                is_inline = fetched_inline;
            } catch (Error e) {
                warning ("Graph attachment meta “%s”: %s", name, e.message);
            }

            Bytes data = new Bytes ({});
            try {
                data = fetch_attachment_bytes_sync (message_id, att_id, cancellable);
            } catch (Error e) {
                warning ("Graph attachment $value “%s”: %s", name.length > 0 ? name : att_id, e.message);
            }

            /* A JPG/PNG file stays a chip. Only a real inline part (signature
             * logo, pasted image) is held for cid: rewrite. */
            var cid = content_id != null ? strip_content_id (content_id) : "";
            if (is_inline && cid.length > 0 && data.get_size () > 0) {
                inline_images.add (new Mail.InlineImage () {
                    cid = cid,
                    mime_type = mime,
                    data = data,
                });
                continue;
            }

            if (name.length == 0)
                name = "attachment";
            file_attachments.add (new Mail.Attachment () {
                filename = name,
                mime_type = mime,
                data = data,
                size_bytes = size > 0 ? size : (int64) data.get_size (),
                content_id = cid.length > 0 ? cid : null,
                inline_part = is_inline,
            });
            }
        }
    }

    private Mail.Attachment load_item_attachment_sync (
        string message_id,
        string attachment_id,
        string name,
        string mime,
        int64 size,
        Cancellable? cancellable
    ) {
        Bytes data = new Bytes ({});
        try {
            data = fetch_attachment_bytes_sync (
                message_id, attachment_id, cancellable, "message/rfc822"
            );
        } catch (Error e) {
            warning (
                "Graph item attachment $value “%s”: %s",
                name.length > 0 ? name : attachment_id,
                e.message
            );
            try {
                data = mime_from_item_attachment (message_id, attachment_id, cancellable);
            } catch (Error e2) {
                warning (
                    "Graph item attachment expand “%s”: %s",
                    name.length > 0 ? name : attachment_id,
                    e2.message
                );
            }
        }
        if (name.length == 0)
            name = _("Forwarded message");
        if (!mime.has_prefix ("message/"))
            mime = "message/rfc822";
        return new Mail.Attachment () {
            filename = name,
            mime_type = mime,
            data = data,
            size_bytes = size > 0 ? size : (int64) data.get_size (),
        };
    }

    /* Fallback when /$value is refused: the expanded item is enough to open
     * the attached mail’s text in the EML viewer. */
    private Bytes mime_from_item_attachment (
        string message_id,
        string attachment_id,
        Cancellable? cancellable
    ) throws GLib.Error {
        var url = ("https://graph.microsoft.com/v1.0/me/messages/%s/attachments/%s"
            + "?$expand=microsoft.graph.itemAttachment/item").printf (
            Uri.escape_string (message_id, null, false),
            Uri.escape_string (attachment_id, null, false)
        );
        var o = get_json_sync (url, cancellable);
        if (!o.has_member ("item")
            || o.get_member ("item").get_node_type () != Json.NodeType.OBJECT)
            return new Bytes ({});
        return rfc822_from_graph_item (o.get_object_member ("item"));
    }

    private static Bytes rfc822_from_graph_item (Json.Object item) {
        var subject = (string_member_or_null (item, "subject") ?? "").replace ("\r", " ").replace ("\n", " ");
        var body = "";
        var html = false;
        if (item.has_member ("body")
            && item.get_member ("body").get_node_type () == Json.NodeType.OBJECT) {
            var b = item.get_object_member ("body");
            body = string_member_or_null (b, "content") ?? "";
            var kind = (string_member_or_null (b, "contentType") ?? "").down ();
            html = kind.contains ("html");
        }
        var mime = new StringBuilder ();
        mime.append ("MIME-Version: 1.0\r\n");
        mime.append ("Subject: ").append (subject).append ("\r\n");
        var from = graph_recipient_line (item, "from");
        if (from.length == 0)
            from = graph_recipient_line (item, "sender");
        if (from.length > 0)
            mime.append ("From: ").append (from).append ("\r\n");
        var to = graph_recipient_line (item, "toRecipients");
        if (to.length > 0)
            mime.append ("To: ").append (to).append ("\r\n");
        var cc = graph_recipient_line (item, "ccRecipients");
        if (cc.length > 0)
            mime.append ("Cc: ").append (cc).append ("\r\n");
        var when = string_member_or_null (item, "sentDateTime")
            ?? string_member_or_null (item, "receivedDateTime");
        if (when != null && when.length > 0)
            mime.append ("Date: ").append (when).append ("\r\n");
        mime.append ("Content-Type: text/%s; charset=utf-8\r\n".printf (html ? "html" : "plain"));
        mime.append ("Content-Transfer-Encoding: 8bit\r\n\r\n");
        mime.append (body);
        return new Bytes (mime.str.data);
    }

    private static string graph_recipient_line (Json.Object item, string field) {
        if (!item.has_member (field))
            return "";
        var member = item.get_member (field);
        if (member.get_node_type () == Json.NodeType.OBJECT) {
            var o = member.get_object ();
            if (o.has_member ("emailAddress")
                && o.get_member ("emailAddress").get_node_type () == Json.NodeType.OBJECT)
                return graph_email (o.get_object_member ("emailAddress"));
            return "";
        }
        if (member.get_node_type () != Json.NodeType.ARRAY)
            return "";
        var builder = new StringBuilder ();
        foreach (var node in member.get_array ().get_elements ()) {
            if (node.get_node_type () != Json.NodeType.OBJECT)
                continue;
            var o = node.get_object ();
            if (!o.has_member ("emailAddress")
                || o.get_member ("emailAddress").get_node_type () != Json.NodeType.OBJECT)
                continue;
            if (builder.len > 0)
                builder.append (", ");
            builder.append (graph_email (o.get_object_member ("emailAddress")));
        }
        return builder.str;
    }

    private static string graph_email (Json.Object email) {
        var addr = (string_member_or_null (email, "address") ?? "").replace ("\r", "").replace ("\n", "");
        var name = (string_member_or_null (email, "name") ?? "").replace ("\r", " ").replace ("\n", " ");
        if (name.length > 0 && addr.length > 0)
            return "%s <%s>".printf (name, addr);
        return addr.length > 0 ? addr : name;
    }

    /** Chip-only convenience (no cid split) — prefer fetch_message_parts_sync. */
    public GenericArray<Mail.Attachment> fetch_message_attachments_sync (
        string message_id,
        Cancellable? cancellable = null
    ) throws GLib.Error {
        GenericArray<Mail.Attachment> files;
        GenericArray<Mail.InlineImage> inlines;
        fetch_message_parts_sync (message_id, out files, out inlines, cancellable);
        return files;
    }

    private void fetch_attachment_meta_sync (
        string message_id,
        string attachment_id,
        out string? content_id,
        out bool is_inline,
        Cancellable? cancellable
    ) throws GLib.Error {
        var url = "https://graph.microsoft.com/v1.0/me/messages/%s/attachments/%s".printf (
            Uri.escape_string (message_id, null, false),
            Uri.escape_string (attachment_id, null, false)
        );
        var o = get_json_sync (url, cancellable);
        content_id = strip_content_id (string_member_or_null (o, "contentId"));
        is_inline = o.has_member ("isInline") && o.get_boolean_member ("isInline");
    }

    private static string strip_content_id (string? cid) {
        if (cid == null || cid.length == 0)
            return "";
        var builder = new StringBuilder ();
        for (int i = 0; i < cid.length; i++) {
            var ch = cid[i];
            if (ch == '<' || ch == '>')
                continue;
            builder.append_c (ch);
        }
        return builder.str.strip ();
    }

    private Bytes fetch_attachment_bytes_sync (
        string message_id,
        string attachment_id,
        Cancellable? cancellable,
        string accept = "*/*"
    ) throws GLib.Error {
        var url = "https://graph.microsoft.com/v1.0/me/messages/%s/attachments/%s/$value".printf (
            Uri.escape_string (message_id, null, false),
            Uri.escape_string (attachment_id, null, false)
        );
        var msg = new Soup.Message ("GET", url);
        msg.request_headers.append ("Authorization", "Bearer " + this.access_token);
        msg.request_headers.append ("Accept", accept);
        Bytes? bytes = null;
        Error? err = null;
        var loop = new MainLoop ();
        this.session.send_and_read_async.begin (msg, Priority.DEFAULT, cancellable, (obj, res) => {
            try {
                bytes = this.session.send_and_read_async.end (res);
            } catch (Error e) {
                err = e;
            }
            loop.quit ();
        });
        loop.run ();
        if (err != null)
            throw new ApiError.HTTP ("Graph attachment GET failed: %s".printf (err.message));
        if (msg.status_code < 200 || msg.status_code >= 300) {
            string detail = bytes != null ? bytes_to_utf8 (bytes.get_data ()) : "";
            throw new ApiError.HTTP (
                "Graph attachment HTTP %u: %s".printf (msg.status_code, detail)
            );
        }
        return bytes ?? new Bytes ({});
    }

    private void patch_json_sync (
        string url,
        string json_body,
        Cancellable? cancellable
    ) throws GLib.Error {
        request_json_sync ("PATCH", url, json_body, cancellable);
    }

    private void post_json_sync (
        string url,
        string json_body,
        Cancellable? cancellable
    ) throws GLib.Error {
        request_json_sync ("POST", url, json_body, cancellable);
    }

    private Json.Object post_json_object_sync (
        string url,
        string json_body,
        Cancellable? cancellable
    ) throws GLib.Error {
        var bytes = request_json_bytes_sync ("POST", url, json_body, cancellable);
        if (bytes == null)
            throw new ApiError.HTTP ("Graph POST returned empty body");
        unowned uint8[] data = bytes.get_data ();
        var parser = new Json.Parser ();
        try {
            parser.load_from_data ((string) data, data.length);
        } catch (Error e) {
            throw new ApiError.JSON ("Graph JSON: %s".printf (e.message));
        }
        var root = parser.get_root ();
        if (root == null || root.get_node_type () != Json.NodeType.OBJECT)
            throw new ApiError.JSON ("Graph response is not a JSON object");
        return root.get_object ();
    }

    private void request_json_sync (
        string method,
        string url,
        string? json_body,
        Cancellable? cancellable
    ) throws GLib.Error {
        request_json_bytes_sync (method, url, json_body, cancellable);
    }

    private Bytes? request_json_bytes_sync (
        string method,
        string url,
        string? json_body,
        Cancellable? cancellable
    ) throws GLib.Error {
        var msg = new Soup.Message (method, url);
        msg.request_headers.append ("Authorization", "Bearer " + this.access_token);
        msg.request_headers.append ("Accept", "application/json");
        if (json_body != null) {
            msg.set_request_body_from_bytes (
                "application/json",
                new Bytes (json_body.data)
            );
        }
        Bytes? bytes = null;
        Error? err = null;
        var loop = new MainLoop ();
        this.session.send_and_read_async.begin (msg, Priority.DEFAULT, cancellable, (obj, res) => {
            try {
                bytes = this.session.send_and_read_async.end (res);
            } catch (Error e) {
                err = e;
            }
            loop.quit ();
        });
        loop.run ();
        if (err != null)
            throw new ApiError.HTTP ("Graph %s failed: %s".printf (method, err.message));
        /* 202 Accepted (sendMail) and 204 No Content (delete) are success. */
        if (msg.status_code < 200 || msg.status_code >= 300) {
            string detail = "";
            if (bytes != null)
                detail = bytes_to_utf8 (bytes.get_data ());
            throw new ApiError.HTTP (
                "Graph %s HTTP %u: %s".printf (method, msg.status_code, detail)
            );
        }
        return bytes;
    }

    private Json.Object get_json_sync (string url, Cancellable? cancellable) throws GLib.Error {
        return get_json_sync_full (url, false, cancellable);
    }

    /* People / users $search require ConsistencyLevel: eventual. */
    private Json.Object get_json_sync_eventual (string url, Cancellable? cancellable) throws GLib.Error {
        return get_json_sync_full (url, true, cancellable);
    }

    private Json.Object get_json_sync_prefer (
        string url,
        string prefer,
        Cancellable? cancellable
    ) throws GLib.Error {
        return get_json_sync_full (url, false, cancellable, prefer);
    }

    private Json.Object get_json_sync_full (
        string url,
        bool eventual,
        Cancellable? cancellable,
        string? prefer = null
    ) throws GLib.Error {
        /* Graph answers 502/503/504 (and 429) now and then for a moment: a
         * GET is safe to ask again, twice, before the caller sees it. */
        for (int attempt = 0; ; attempt++) {
            try {
                return get_json_once (url, eventual, cancellable, prefer);
            } catch (ApiError.BUSY e) {
                if (attempt >= 2)
                    throw new ApiError.HTTP (e.message);
                var wait_ms = int.min (this.retry_after_ms, 5000);
                if (wait_ms <= 0)
                    wait_ms = 1000 * (attempt + 1);
                for (int slept = 0; slept < wait_ms; slept += 100) {
                    if (cancellable != null && cancellable.is_cancelled ())
                        throw new IOError.CANCELLED ("cancelled");
                    Thread.usleep (100 * 1000);
                }
            }
        }
    }

    /* Retry-After of the last BUSY answer on this client, in ms (0: none). */
    private int retry_after_ms;

    private Json.Object get_json_once (
        string url,
        bool eventual,
        Cancellable? cancellable,
        string? prefer
    ) throws GLib.Error {
        var msg = new Soup.Message ("GET", url);
        msg.request_headers.append ("Authorization", "Bearer " + this.access_token);
        msg.request_headers.append ("Accept", "application/json");
        if (eventual)
            msg.request_headers.append ("ConsistencyLevel", "eventual");
        if (prefer != null && prefer.length > 0)
            msg.request_headers.append ("Prefer", prefer);

        Bytes? bytes = null;
        Error? err = null;
        /* Shared Soup.Session + worker threads: use the default MainLoop so
         * callbacks land where the session already dispatches (same pattern as
         * folder/body Graph). A private MainContext here deadlocks startup. */
        var loop = new MainLoop ();
        this.session.send_and_read_async.begin (msg, Priority.DEFAULT, cancellable, (obj, res) => {
            try {
                bytes = this.session.send_and_read_async.end (res);
            } catch (Error e) {
                err = e;
            }
            loop.quit ();
        });
        loop.run ();
        if (err != null)
            throw new ApiError.HTTP ("Graph GET failed: %s".printf (err.message));
        if (bytes == null)
            throw new ApiError.HTTP ("Graph GET returned empty body");
        unowned uint8[] data = bytes.get_data ();
        if (msg.status_code == 410) {
            throw new ApiError.DELTA_GONE (
                "Graph HTTP 410: delta token gone — %s".printf (bytes_to_utf8 (data))
            );
        }
        if (msg.status_code == 429 || msg.status_code == 502
            || msg.status_code == 503 || msg.status_code == 504) {
            this.retry_after_ms = 0;
            var after = msg.response_headers.get_one ("Retry-After");
            int seconds = 0;
            if (after != null && int.try_parse (after.strip (), out seconds) && seconds > 0)
                this.retry_after_ms = seconds * 1000;
            throw new ApiError.BUSY (
                "Graph HTTP %u: %s".printf (msg.status_code, bytes_to_utf8 (data))
            );
        }
        if (msg.status_code < 200 || msg.status_code >= 300) {
            throw new ApiError.HTTP (
                "Graph HTTP %u: %s".printf (msg.status_code, bytes_to_utf8 (data))
            );
        }
        /* Soup Bytes are not NUL-terminated — always pass length to Json.Parser
         * or GLib walks past the buffer (random UTF-8 / '\\177' parse errors). */
        var parser = new Json.Parser ();
        try {
            parser.load_from_data ((string) data, data.length);
        } catch (Error e) {
            throw new ApiError.JSON ("Graph JSON: %s".printf (e.message));
        }
        var root = parser.get_root ();
        if (root == null || root.get_node_type () != Json.NodeType.OBJECT) {
            throw new ApiError.JSON ("Graph response is not a JSON object");
        }
        return root.get_object ();
    }

    private static string? string_member_or_null (Json.Object o, string name) {
        if (!o.has_member (name) || o.get_member (name) == null || o.get_member (name).is_null ())
            return null;
        return o.get_string_member (name);
    }

    private static string? format_recipient (Json.Object o, string member) {
        if (!o.has_member (member) || o.get_member (member) == null
            || o.get_member (member).is_null ())
            return null;
        var from_o = o.get_object_member (member);
        if (!from_o.has_member ("emailAddress"))
            return null;
        var ea = from_o.get_object_member ("emailAddress");
        var n = ea.has_member ("name") ? ea.get_string_member ("name") : "";
        var a = ea.has_member ("address") ? ea.get_string_member ("address") : "";
        if ((n == null || n.length == 0) && (a == null || a.length == 0))
            return null;
        if (n == null || n.length == 0)
            return a;
        if (a == null || a.length == 0)
            return n;
        return "%s <%s>".printf (n, a);
    }

    private static string? format_recipients_array (Json.Object o, string member) {
        if (!o.has_member (member) || o.get_member (member) == null
            || o.get_member (member).is_null ())
            return null;
        if (o.get_member (member).get_node_type () != Json.NodeType.ARRAY)
            return null;
        var parts = new GenericArray<string> ();
        foreach (var node in o.get_array_member (member).get_elements ()) {
            var ro = node.get_object ();
            if (!ro.has_member ("emailAddress"))
                continue;
            var ea = ro.get_object_member ("emailAddress");
            var n = ea.has_member ("name") ? ea.get_string_member ("name") : "";
            var a = ea.has_member ("address") ? ea.get_string_member ("address") : "";
            if (a != null && a.length > 0 && n != null && n.length > 0)
                parts.add ("%s <%s>".printf (n, a));
            else if (a != null && a.length > 0)
                parts.add (a);
            else if (n != null && n.length > 0)
                parts.add (n);
        }
        if (parts.length == 0)
            return null;
        var sb = new StringBuilder ();
        for (uint i = 0; i < parts.length; i++) {
            if (i > 0)
                sb.append (", ");
            sb.append (parts[i]);
        }
        return sb.str;
    }

    private static string bytes_to_utf8 (uint8[] data) {
        if (data.length == 0)
            return "";
        /* Bound the view to data.length so we never read heap past the Bytes. */
        var raw = (string) data;
        if (raw.validate (data.length))
            return raw.substring (0, data.length);
        return raw.make_valid (data.length);
    }
}
