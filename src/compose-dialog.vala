public class Mail.ComposeWindow : Adw.ApplicationWindow {
    private const int64 MAX_ATTACHMENT_BYTES = 50 * 1024 * 1024;

    private Settings settings;
    private MailBackend session;
    private SignatureStore signature_store;
    private GenericArray<Account> accounts = new GenericArray<Account> ();
    private Gtk.DropDown? from_drop;
    private RecipientEditor to_row;
    private RecipientEditor cc_row;
    private RecipientEditor bcc_row;
    private Adw.EntryRow subject_row;
    private ComposeHtmlView body_view;
    private Gtk.Button send_button;
    private Adw.WrapBox attachments_box;
    private Gtk.DropDown signature_drop;
    private Adw.ToastOverlay toast_overlay;
    private GenericArray<Attachment> attachments = new GenericArray<Attachment> ();
    private GenericArray<MailSignature> signatures = new GenericArray<MailSignature> ();
    private GenericArray<string> font_families = new GenericArray<string> ();
    private Gtk.DropDown font_drop;
    private Gtk.DropDown size_drop;
    private Gtk.ToggleButton? bold_toggle;
    private Gtk.ToggleButton? italic_toggle;
    private Gtk.ToggleButton? underline_toggle;
    private Gtk.ToggleButton? strike_toggle;
    private Gtk.Box format_style_box;
    private Gtk.Popover format_style_popover;
    private bool format_style_open;
    private string format_bold = "0";
    private string format_italic = "0";
    private string format_underline = "0";
    private string format_strike = "0";
    private HashTable<string, uint8> recent_drops = new HashTable<string, uint8> (str_hash, str_equal);
    private uint toolbar_live_idle;
    private bool force_close;
    private bool prompting;
    private bool sending;
    private bool rebuilding_signatures;
    private bool toolbar_live;
    private bool focus_to_field;
    private bool skip_initial_signature;
    private bool body_mutated;
    private bool attachment_offer_done;
    private bool draft_save_in_progress;
    private bool draft_save_queued;
    /* Saved by the timer, not by the user: closing still asks, and Discard
     * removes that draft. */
    private bool autosaved_unconfirmed;
    private const uint AUTOSAVE_SECONDS = 30;
    /* Local crash copy (see compose-recovery.vala): cheap, so more often. */
    private const uint RECOVERY_SECONDS = 10;
    private uint recovery_source;
    private bool recovery_busy;
    private string? recovery_signature;
    private string? recovery_files_signature;
    private GenericSet<string> original_participants = new GenericSet<string> (str_hash, str_equal);
    private uint signature_index;
    private string compose_id;
    private string initial_to;
    private string initial_cc;
    private string initial_bcc;
    private string initial_subject;
    private string initial_body;
    private uint initial_attachment_count;
    private MessageContent? reply_of;
    private MessageContent? thread_of;
    private bool is_forward;
    private Message? editing_draft;
    private Folder? editing_draft_folder;
    private Account? editing_draft_account;
    private Gtk.ToggleButton priority_toggle;
    private bool initial_high_priority;

    public ComposeWindow (
        Gtk.Application app,
        MailBackend session,
        AccountStore store,
        Account? selected,
        string? to = null,
        string? cc = null,
        string? subject = null,
        MessageContent? quoted = null,
        bool forward_quote = false,
        string? bcc = null,
        bool resend = false,
        Message? editing_draft = null,
        Folder? editing_draft_folder = null
    ) {
        var settings = new Settings (Config.APP_ID);
        var editing = editing_draft != null;
        Object (
            application: app,
            title: editing ? _("Edit Draft") : _("New Message"),
            default_width: settings.get_int ("compose-width").clamp (480, 4000),
            default_height: settings.get_int ("compose-height").clamp (360, 4000)
        );

        this.settings = settings;
        this.signature_store = new SignatureStore (settings);
        this.signature_store.migrate_if_needed (store);
        this.session = session;
        this.compose_id = OutboxStore.new_id ();
        this.editing_draft = editing_draft;
        this.editing_draft_folder = editing_draft_folder;
        this.editing_draft_account = selected;
        /* Promote local-draft-* → server UID must update replace_uid for the next save. */
        this.session.draft_saved.connect (on_session_draft_saved);
        var edit_body = resend || editing;
        this.reply_of = (!forward_quote && !edit_body) ? quoted : null;
        this.thread_of = thread_parent_for_compose (quoted, forward_quote, edit_body, editing);
        this.is_forward = forward_quote;
        this.initial_high_priority = edit_body && quoted != null && quoted.high_priority;
        this.focus_to_field = quoted == null || forward_quote;
        this.skip_initial_signature = edit_body;
        resizable = true;
        width_request = 480;
        height_request = 360;

        if (Config.PROFILE == "development")
            add_css_class ("devel");

        this.send_button = new Gtk.Button () {
            sensitive = false,
            tooltip_text = _("Send"),
        };
        this.send_button.add_css_class ("suggested-action");
        this.send_button.add_css_class ("pill");
        this.send_button.add_css_class ("compose-send");
        var send_box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 4) {
            valign = Gtk.Align.CENTER,
        };
        send_box.append (new Gtk.Image.from_icon_name (Utils.icon_compose_send_on_accent ()));
        send_box.append (new Gtk.Label (_("Send")));
        this.send_button.child = send_box;
        this.send_button.clicked.connect (() => send.begin ());

        var header = new Adw.HeaderBar ();
        header.pack_start (header_icon ("document-save-symbolic", _("Save Draft"), () => save_draft_now.begin ()));
        header.pack_start (header_icon ("document-print-symbolic", _("Print"), () => print_message ()));
        header.pack_start (this.send_button);

        var from_model = new Gtk.StringList (null);
        uint selected_index = 0;
        for (uint i = 0; i < store.items.get_n_items (); i++) {
            var account = (Account) store.items.get_item (i);
            if (!Utils.is_sendable (account))
                continue;

            if (selected != null && (account.uid == selected.uid || account.source_uid == selected.source_uid))
                selected_index = this.accounts.length;

            this.accounts.add (account);
            var identity = session.get_identity (account);
            var label = identity != null
                ? "%s <%s>".printf (identity.name, identity.address)
                : account.display_name;
            from_model.append (label);
        }

        this.to_row = new RecipientEditor (_("To"), to);
        this.cc_row = new RecipientEditor (_("Cc"), cc);
        this.bcc_row = new RecipientEditor (_("Bcc"), bcc);
        var mail_app = app as Application;
        if (mail_app != null) {
            this.to_row.bind_contacts (mail_app.contacts);
            this.cc_row.bind_contacts (mail_app.contacts);
            this.bcc_row.bind_contacts (mail_app.contacts);
            sync_prefer_account ();
        }
        this.bcc_row.visible = bcc != null && bcc.strip ().length > 0;
        this.subject_row = new Adw.EntryRow () {
            title = _("Subject"),
        };
        this.to_row.recipients_changed.connect (update_send_sensitive);
        this.to_row.recipients_changed.connect (on_compose_recipients_changed);
        this.cc_row.recipients_changed.connect (on_compose_recipients_changed);
        this.bcc_row.recipients_changed.connect (on_compose_recipients_changed);
        remember_original_participants ();
        this.initial_to = this.to_row.text;
        this.initial_cc = this.cc_row.text;
        this.initial_bcc = this.bcc_row.text;
        this.initial_subject = subject ?? "";
        this.initial_attachment_count = 0;

        this.signature_drop = new Gtk.DropDown (null, null) {
            valign = Gtk.Align.CENTER,
            vexpand = false,
            tooltip_text = _("Signature"),
        };
        this.signature_drop.add_css_class ("compose-from-signature");
        this.signature_drop.factory = ellipsize_string_factory ();
        this.signature_drop.notify["selected"].connect (on_signature_selected);

        var fields = new Adw.PreferencesGroup () {
            hexpand = true,
        };
        fields.add (build_from_row (from_model, selected_index));
        fields.add (this.to_row);
        fields.add (this.cc_row);
        fields.add (this.bcc_row);
        fields.add (this.subject_row);
        reload_signature_model ();
        this.settings.changed["account-signatures"].connect (() => {
            reload_signature_model ();
            if (this.toolbar_live)
                apply_selected_signature.begin ();
        });

        var clamp = new Adw.Clamp () {
            child = fields,
            maximum_size = 4000,
            tightening_threshold = 400,
            hexpand = true,
            margin_top = 12,
            margin_start = 12,
            margin_end = 12,
            margin_bottom = 8,
        };

        var initial_signature = "";
        if (!this.skip_initial_signature
            && this.signature_index > 0
            && this.signature_index <= this.signatures.length)
            initial_signature = this.signatures[this.signature_index - 1].compose_html ();

        var own_signatures_html = new StringBuilder ();
        foreach (var signature in this.signatures)
            own_signatures_html.append (signature.compose_html ());
        this.body_view = new ComposeHtmlView (
            quoted,
            forward_quote,
            !this.focus_to_field,
            edit_body,
            initial_signature,
            null,
            Utils.compose_content_policy_meta (
                settings,
                quoted,
                selected,
                selected != null ? session.get_identity (selected) : null,
                own_signatures_html.str
            )
        );
        this.body_view.files_dropped.connect ((files) => handle_dropped_files.begin (files));
        this.body_view.content_changed.connect (() => {
            this.body_mutated = true;
        });
        this.body_view.send_requested.connect (send_from_shortcut);
        this.initial_body = "";
        this.body_view.ready.connect (() => {
            if (this.skip_initial_signature) {
                this.rebuilding_signatures = true;
                this.signature_drop.selected = 0;
                this.signature_index = 0;
                this.rebuilding_signatures = false;
            }
            finish_compose_ready ();
        });

        if (subject != null && subject.length > 0)
            this.subject_row.text = subject;
        skip_toolbar_on_tab (this.subject_row);

        this.attachments_box = new Adw.WrapBox () {
            visible = false,
            hexpand = true,
            vexpand = false,
            child_spacing = 8,
            line_spacing = 6,
            justify = Adw.JustifyMode.NONE,
            wrap_policy = Adw.WrapPolicy.NATURAL,
            margin_start = 12,
            margin_end = 12,
            margin_top = 8,
            margin_bottom = 4,
        };
        this.attachments_box.add_css_class ("compose-attachments");

        if ((forward_quote || edit_body) && quoted != null)
            add_attachments_from (quoted);

        this.initial_attachment_count = this.attachments.length;

        var box = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);
        box.append (clamp);
        box.append (new Gtk.Separator (Gtk.Orientation.HORIZONTAL));
        var format_bar = build_toolbar ();
        exclude_from_tab_chain (format_bar);
        format_bar.realize.connect (() => exclude_from_tab_chain (format_bar));
        exclude_from_tab_chain (this.attachments_box);
        box.append (format_bar);
        box.append (this.attachments_box);
        box.append (this.body_view);

        var toolbar = new Adw.ToolbarView () {
            content = box,
        };
        toolbar.add_top_bar (header);

        this.toast_overlay = new Adw.ToastOverlay () {
            child = toolbar,
        };
        this.content = this.toast_overlay;
        add_file_drop_target (this);

        close_request.connect (on_close_request);
        Timeout.add_seconds (AUTOSAVE_SECONDS, () => {
            if (this.force_close)
                return Source.REMOVE;
            autosave_draft.begin ();
            return Source.CONTINUE;
        });
        this.recovery_source = Timeout.add_seconds (RECOVERY_SECONDS, () => {
            if (this.force_close) {
                this.recovery_source = 0;
                return Source.REMOVE;
            }
            write_recovery.begin ();
            return Source.CONTINUE;
        });
        add_send_shortcut ();
        update_send_sensitive ();
    }

    private void add_send_shortcut () {
        var shortcuts = new Gtk.ShortcutController () {
            scope = Gtk.ShortcutScope.LOCAL,
        };
        string[] triggers = { "<Control>Return", "<Control>KP_Enter" };
        foreach (var trigger in triggers) {
            var parsed = Gtk.ShortcutTrigger.parse_string (trigger);
            if (parsed == null)
                continue;
            shortcuts.add_shortcut (new Gtk.Shortcut (parsed, new Gtk.CallbackAction ((widget, args) => {
                send_from_shortcut ();
                return true;
            })));
        }
        add_controller (shortcuts);
    }

    private void send_from_shortcut () {
        if (!this.send_button.sensitive || this.sending)
            return;
        send.begin ();
    }

    private void disconnect_draft_signals () {
        this.session.draft_saved.disconnect (on_session_draft_saved);
    }

    private void on_session_draft_saved (Account account, Message? draft, string? replaced_uid) {
        if (draft == null || this.editing_draft == null || replaced_uid == null)
            return;
        if (this.editing_draft.uid != replaced_uid)
            return;
        if (this.editing_draft_account != null
            && account.uid != this.editing_draft_account.uid
            && (account.source_uid ?? "") != (this.editing_draft_account.source_uid ?? ""))
            return;
        this.editing_draft = draft;
        if (this.editing_draft_folder != null) {
            draft.folder_full_name = this.editing_draft_folder.full_name;
            draft.folder_name = this.editing_draft_folder.name;
        }
    }

    public void adopt_compose_id (string id) {
        if (id == null || id.length == 0)
            return;
        if (id != this.compose_id)
            ComposeRecovery.remove (this.compose_id);
        this.compose_id = id;
        this.recovery_signature = null;
        this.recovery_files_signature = null;
    }

    /* Reopened from a local copy after Letter closed without saving it:
     * closing asks again instead of dropping it silently. */
    public void mark_recovered () {
        this.body_mutated = true;
        this.toast_overlay.add_toast (new Adw.Toast (
            _("Recovered: Letter closed before this message was sent or saved.")
        ) {
            timeout = 0,
        });
    }

    private async void write_recovery () {
        if (this.force_close || this.sending || !this.toolbar_live || this.recovery_busy)
            return;
        this.recovery_busy = true;
        try {
            string plain;
            string html;
            yield this.body_view.get_bodies (out plain, out html);
            if (this.force_close || this.sending)
                return;
            if (!has_draft_worthy_content (plain)) {
                if (this.recovery_signature != null)
                    ComposeRecovery.remove (this.compose_id);
                this.recovery_signature = null;
                this.recovery_files_signature = null;
                return;
            }
            var signature = string.join ("\x1f",
                this.to_row.text, this.cc_row.text, this.bcc_row.text,
                this.subject_row.text, html, this.priority_toggle.active ? "1" : "0");
            var files = new StringBuilder ();
            for (uint i = 0; i < this.attachments.length; i++)
                files.append_printf ("%s\x1f%" + int64.FORMAT + "\x1e",
                    this.attachments[i].filename ?? "",
                    this.attachments[i].data != null ? (int64) this.attachments[i].data.get_size () : this.attachments[i].size_bytes);
            var files_changed = files.str != this.recovery_files_signature;
            if (signature == this.recovery_signature && !files_changed)
                return;
            var account = selected_account ();
            var copy = new ComposeRecovery () {
                id = this.compose_id,
                account_uid = account != null ? (account.source_uid ?? account.uid) : "",
                to = this.to_row.text,
                cc = this.cc_row.text,
                bcc = this.bcc_row.text,
                subject = this.subject_row.text,
                plain = plain,
                html = html,
                high_priority = this.priority_toggle.active,
                is_forward = this.is_forward,
                attachments = this.attachments,
            };
            if (this.thread_of != null) {
                copy.reply_uid = this.thread_of.uid;
                copy.reply_message_id = this.thread_of.message_id;
                copy.reply_in_reply_to = this.thread_of.in_reply_to;
                copy.reply_conversation_id = this.thread_of.conversation_id;
            }
            copy.save (files_changed);
            this.recovery_signature = signature;
            this.recovery_files_signature = files.str;
        } catch (Error e) {
            debug ("Compose recovery copy failed: %s", e.message);
        } finally {
            this.recovery_busy = false;
        }
    }

    public void set_thread_parent (MessageContent? thread) {
        this.thread_of = thread;
    }

    public void attach_pending_files (GenericArray<Attachment> files) {
        for (uint i = 0; i < files.length; i++) {
            var source = files[i];
            if (already_has_attachment (source))
                continue;
            this.attachments.add (new Attachment () {
                filename = source.filename,
                mime_type = source.mime_type,
                data = source.data,
                file = source.file,
            });
        }
        this.initial_attachment_count = this.attachments.length;
        refresh_attachment_chips ();
    }

    private OutboxStore? outbox_store () {
        var app = get_application () as Application;
        return app != null ? app.outbox : null;
    }

    private bool has_draft_worthy_content (string plain) {
        if (this.to_row.text.strip ().length > 0)
            return true;
        if (this.cc_row.text.strip ().length > 0)
            return true;
        if (this.bcc_row.text.strip ().length > 0)
            return true;
        if (this.subject_row.text.strip ().length > 0)
            return true;
        if (this.attachments.length > 0)
            return true;
        return plain.strip ().length > 0;
    }

    private static MessageContent? thread_parent_for_compose (
        MessageContent? quoted,
        bool forward_quote,
        bool edit_body,
        bool editing_draft
    ) {
        if (quoted == null)
            return null;
        /* Forwards keep Conversation-ID / Thread-Index / References so the
         * sent copy joins the same conversation in Letter (and clients that
         * honour those headers). */
        if (forward_quote)
            return quoted;
        if (!edit_body)
            return quoted;
        if (!editing_draft)
            return null;

        /* Keep reply threading from the stored draft headers. */
        var parent = quoted.in_reply_to;
        if (parent == null || parent.strip ().length == 0)
            return null;
        return new MessageContent () {
            message_id = parent,
            in_reply_to = parent,
            references = quoted.references ?? parent,
        };
    }

    private delegate void HeaderClicked ();

    private Gtk.Button header_icon (string icon, string tooltip, HeaderClicked clicked) {
        var button = new Gtk.Button.from_icon_name (Utils.icon (icon)) {
            tooltip_text = tooltip,
        };
        button.add_css_class ("flat");
        button.add_css_class ("message-action-button");
        button.clicked.connect (() => clicked ());
        return button;
    }

    public async bool offer_close () {
        persist_size ();
        if (this.force_close)
            return true;
        if (this.prompting) {
            present_for_attention ();
            return false;
        }

        this.prompting = true;
        var body = this.initial_body;
        try {
            body = yield this.body_view.get_plain ();
        } catch (Error e) {
        }

        if (!has_unsaved_changes (body) && !this.autosaved_unconfirmed) {
            this.force_close = true;
            this.prompting = false;
            close ();
            return true;
        }

        present_for_attention ();
        yield prompt_close ();
        return this.force_close;
    }

    public void present_for_attention () {
        present ();
    }

    private Account? selected_account () {
        if (this.from_drop != null) {
            var index = this.from_drop.selected;
            if (index == Gtk.INVALID_LIST_POSITION || index >= this.accounts.length)
                return null;

            return this.accounts[index];
        }

        return this.accounts.length > 0 ? this.accounts[0] : null;
    }

    private void update_send_sensitive () {
        this.send_button.sensitive = selected_account () != null && !this.to_row.is_empty;
    }

    private void remember_original_participants () {
        if (this.reply_of == null)
            return;

        add_participant_email (this.reply_of.from_email);
        add_participant_email (Utils.email_from_header (this.reply_of.from));
        add_participant_recipients (this.reply_of.to_recipients);
        add_participant_recipients (this.reply_of.cc_recipients);
        add_participant_recipients (this.reply_of.bcc_recipients);
        add_participant_recipients (Utils.parse_recipient_list (this.reply_of.to));
        add_participant_recipients (Utils.parse_recipient_list (this.reply_of.cc));
        add_participant_recipients (Utils.parse_recipient_list (this.reply_of.bcc));
    }

    private void add_participant_recipients (GenericArray<Recipient>? recipients) {
        if (recipients == null)
            return;
        for (uint i = 0; i < recipients.length; i++)
            add_participant_email (recipients[i].email);
    }

    private void add_participant_email (string? raw) {
        var email = Utils.sanitize_recipient_text (raw).down ();
        if (email.contains ("@"))
            this.original_participants.add (email);
    }

    private void on_compose_recipients_changed () {
        maybe_offer_original_attachments.begin ();
    }

    private bool reply_has_original_attachments () {
        return this.reply_of != null
            && this.reply_of.attachments != null
            && this.reply_of.attachments.length > 0;
    }

    private bool compose_has_new_recipient () {
        return row_has_new_recipient (this.to_row)
            || row_has_new_recipient (this.cc_row)
            || row_has_new_recipient (this.bcc_row);
    }

    private bool row_has_new_recipient (RecipientEditor row) {
        var recipients = row.recipients ();
        for (uint i = 0; i < recipients.length; i++) {
            var email = Utils.sanitize_recipient_text (recipients[i].email).down ();
            if (email.contains ("@") && !this.original_participants.contains (email))
                return true;
        }
        return false;
    }

    private bool already_has_attachment (Attachment source) {
        var name = source.filename ?? "";
        var size = source.data != null ? source.data.get_size () : 0;
        for (uint i = 0; i < this.attachments.length; i++) {
            var listed = this.attachments[i];
            if ((listed.filename ?? "") != name)
                continue;
            var listed_size = listed.data != null ? listed.data.get_size () : 0;
            if (listed_size == size)
                return true;
        }
        return false;
    }

    private bool missing_original_attachments () {
        if (!reply_has_original_attachments ())
            return false;
        for (uint i = 0; i < this.reply_of.attachments.length; i++) {
            if (!already_has_attachment (this.reply_of.attachments[i]))
                return true;
        }
        return false;
    }

    private async void maybe_offer_original_attachments () {
        if (this.attachment_offer_done || this.prompting)
            return;
        if (!reply_has_original_attachments () || !missing_original_attachments ())
            return;
        if (!compose_has_new_recipient ())
            return;

        this.attachment_offer_done = true;
        this.prompting = true;
        var count = this.reply_of.attachments.length;
        var dialog = new Adw.AlertDialog (
            _("Include original attachments?"),
            ngettext (
                "You added someone who did not receive the original message. Attach the file from that message?",
                "You added someone who did not receive the original message. Attach the files from that message?",
                count
            )
        );
        dialog.add_response ("skip", _("Don't Attach"));
        dialog.add_response ("attach", _("Attach"));
        dialog.set_response_appearance ("attach", Adw.ResponseAppearance.SUGGESTED);
        dialog.default_response = "attach";
        dialog.close_response = "skip";

        var response = yield dialog.choose (this, null);
        this.prompting = false;
        if (response == "attach")
            add_attachments_from (this.reply_of);
    }

    private void add_attachments_from (MessageContent content) {
        if (content.attachments == null)
            return;

        var added = false;
        for (uint i = 0; i < content.attachments.length; i++) {
            var source = content.attachments[i];
            if (already_has_attachment (source))
                continue;
            this.attachments.add (new Attachment () {
                filename = source.filename,
                mime_type = source.mime_type,
                data = source.data,
                file = source.file,
            });
            added = true;
        }
        if (added)
            refresh_attachment_chips ();
    }

    private void focus_initial_field () {
        if (this.focus_to_field)
            this.to_row.grab_focus ();
        else
            this.body_view.grab_focus ();
    }

    private void finish_compose_ready () {
        this.toolbar_live = true;
        focus_initial_field ();
        this.body_view.get_plain.begin ((p, pres) => {
            try {
                this.initial_body = this.body_view.get_plain.end (pres);
            } catch (Error e) {
                this.initial_body = "";
            }
        });
        if (this.focus_to_field) {
            Idle.add (() => {
                this.to_row.grab_focus ();
                return Source.REMOVE;
            });
        }
    }

    private bool is_dirty_headers () {
        return this.to_row.text != this.initial_to
            || this.cc_row.text != this.initial_cc
            || this.bcc_row.text != this.initial_bcc
            || this.subject_row.text != this.initial_subject
            || this.attachments.length != this.initial_attachment_count
            || this.priority_toggle.active != this.initial_high_priority;
    }

    private bool has_unsaved_changes (string? plain_body = null) {
        if (is_dirty_headers () || this.body_mutated)
            return true;
        if (plain_body != null)
            return plain_body != this.initial_body;
        return false;
    }

    private void persist_size () {
        if (maximized)
            return;

        this.settings.set_int ("compose-width", get_width ().clamp (480, 4000));
        this.settings.set_int ("compose-height", get_height ().clamp (360, 4000));
    }

    private bool on_close_request () {
        persist_size ();
        if (this.force_close) {
            disconnect_draft_signals ();
            /* Sent, saved or discarded: the crash copy has done its job. */
            if (this.recovery_source != 0) {
                Source.remove (this.recovery_source);
                this.recovery_source = 0;
            }
            ComposeRecovery.remove (this.compose_id);
            return false;
        }

        if (this.prompting) {
            present_for_attention ();
            return true;
        }
        offer_close.begin ();
        return true;
    }

    private async void prompt_close () {
        this.prompting = true;
        present_for_attention ();
        var updating = this.editing_draft != null && !this.autosaved_unconfirmed;
        var dialog = new Adw.AlertDialog (
            updating ? _("Save changes to draft?") : _("Save this message as a draft?"),
            updating
                ? _("Your latest edits will update the draft in Drafts.")
                : _("It will be stored in Drafts so you can finish it later.")
        );
        dialog.add_response ("discard", _("Discard"));
        dialog.add_response ("cancel", _("Keep Editing"));
        dialog.add_response ("save", updating ? _("Save Changes") : _("Save Draft"));
        dialog.set_response_appearance ("discard", Adw.ResponseAppearance.DESTRUCTIVE);
        dialog.set_response_appearance ("save", Adw.ResponseAppearance.SUGGESTED);
        dialog.default_response = "save";
        dialog.close_response = "cancel";

        var response = yield dialog.choose (this, null);
        this.prompting = false;

        if (response == "save") {
            try {
                var saved = yield save_draft ();
                if (!saved) {
                    this.toast_overlay.add_toast (new Adw.Toast (_("Nothing to save yet.")) {
                        timeout = 3,
                    });
                    return;
                }
                this.force_close = true;
                close ();
            } catch (Error e) {
                this.toast_overlay.add_toast (new Adw.Toast (e.message) {
                    timeout = 5,
                });
            }
        } else if (response == "discard") {
            yield finish_editing_draft (null, null, null);
            this.force_close = true;
            close ();
        }
    }

    private async bool save_draft () throws Error {
        var saved = yield save_draft_to_folder ();
        if (saved)
            this.autosaved_unconfirmed = false;
        return saved;
    }

    /* A crash, a power cut or a forgotten window must not cost a long
     * message: changed content goes to Drafts every AUTOSAVE_SECONDS. */
    private async void autosave_draft () {
        if (this.force_close || this.sending || this.prompting
            || !this.toolbar_live || this.draft_save_in_progress)
            return;
        string body;
        try {
            body = yield this.body_view.get_plain ();
        } catch (Error e) {
            return;
        }
        if (!has_unsaved_changes (body) || this.force_close || this.sending)
            return;
        try {
            if (yield save_draft_to_folder ()) {
                this.autosaved_unconfirmed = true;
                Utils.sync_log ("compose: draft autosaved");
            }
        } catch (Error e) {
            debug ("Draft autosave failed: %s", e.message);
        }
    }

    private async bool save_draft_to_folder () throws Error {
        while (this.draft_save_in_progress) {
            this.draft_save_queued = true;
            Timeout.add (50, save_draft_to_folder.callback);
            yield;
        }

        this.draft_save_in_progress = true;
        var any = false;
        try {
            do {
                this.draft_save_queued = false;
                if (yield save_draft_to_folder_once ())
                    any = true;
            } while (this.draft_save_queued);
        } finally {
            this.draft_save_in_progress = false;
        }
        return any;
    }

    private async bool save_draft_to_folder_once () throws Error {
        var account = selected_account ();
        if (account == null) {
            throw new IOError.FAILED (_("This account has no sending identity."));
        }

        this.to_row.commit_pending ();
        this.cc_row.commit_pending ();
        this.bcc_row.commit_pending ();
        string plain;
        string html;
        yield this.body_view.get_bodies (out plain, out html);
        if (!has_draft_worthy_content (plain))
            return false;

        Folder? drafts_folder;
        var replace_uid = this.editing_draft?.uid;
        var replace_folder = this.editing_draft_folder;
        var saved = yield this.session.save_draft (
            account,
            this.to_row.text,
            this.cc_row.text,
            this.subject_row.text,
            plain,
            html,
            this.bcc_row.text,
            this.attachments,
            this.thread_of,
            this.is_forward,
            this.priority_toggle.active,
            null,
            replace_uid,
            replace_folder,
            out drafts_folder
        );
        if (saved == null)
            return false;
        yield finish_editing_draft (account, saved, drafts_folder);
        this.body_mutated = false;
        yield remember_clean_state ();
        return true;
    }

    private async void remember_clean_state () {
        this.initial_to = this.to_row.text;
        this.initial_cc = this.cc_row.text;
        this.initial_bcc = this.bcc_row.text;
        this.initial_subject = this.subject_row.text;
        this.initial_attachment_count = this.attachments.length;
        this.initial_high_priority = this.priority_toggle.active;
        try {
            this.initial_body = yield this.body_view.get_plain ();
        } catch (Error e) {
        }
    }

    private async void save_draft_now () {
        try {
            var saved = yield save_draft ();
            this.toast_overlay.add_toast (new Adw.Toast (
                saved ? _("Saved to Drafts") : _("Nothing to save yet.")
            ) {
                timeout = 3,
            });
        } catch (Error e) {
            this.toast_overlay.add_toast (new Adw.Toast (e.message) {
                timeout = 5,
            });
        }
    }

    private void print_message () {
        this.body_view.print (this);
    }

    private async void send () {
        var account = selected_account ();
        if (account == null || this.sending)
            return;

        this.sending = true;
        this.to_row.commit_pending ();
        this.cc_row.commit_pending ();
        this.bcc_row.commit_pending ();
        this.send_button.sensitive = false;
        Idle.add (send.callback);
        yield;
        /* An autosave in flight would leave its draft behind after sending. */
        while (this.draft_save_in_progress) {
            Timeout.add (50, send.callback);
            yield;
        }

        string plain;
        string html;
        try {
            yield this.body_view.get_bodies (out plain, out html);
        } catch (Error body_error) {
            this.sending = false;
            this.send_button.sensitive = true;
            this.toast_overlay.add_toast (new Adw.Toast (body_error.message) {
                timeout = 5,
            });
            return;
        }

        var to = this.to_row.text;
        var cc = this.cc_row.text;
        var bcc = this.bcc_row.text;
        var subject = this.subject_row.text;
        var attachments = this.attachments;
        var thread_of = this.thread_of;
        var to_recipients = this.to_row.recipients ();
        var cc_recipients = this.cc_row.recipients ();
        var session = this.session;
        var app = get_application () as Application;
        var store = outbox_store ();

        try {
            session.ensure_can_send (account, to, cc, bcc);
        } catch (Error valid_error) {
            this.sending = false;
            this.send_button.sensitive = true;
            this.toast_overlay.add_toast (new Adw.Toast (Utils.friendly_send_error (valid_error)) {
                timeout = 5,
            });
            return;
        }

        if (store == null) {
            this.sending = false;
            this.send_button.sensitive = true;
            this.toast_overlay.add_toast (new Adw.Toast (_("Mail is not ready to send yet.")) {
                timeout = 5,
            });
            return;
        }

        /* Persist to the local Outbox before closing so a crash mid-send
         * never loses the message. The Outbox pump sends on its own path. */
        try {
            yield store.enqueue_outbox (
                account,
                to,
                cc,
                bcc,
                subject,
                plain,
                html,
                this.is_forward,
                thread_of,
                attachments,
                this.priority_toggle.active
            );
        } catch (Error enqueue_error) {
            this.sending = false;
            this.send_button.sensitive = true;
            this.toast_overlay.add_toast (new Adw.Toast (enqueue_error.message) {
                timeout = 5,
            });
            return;
        }

        yield replace_editing_draft ();
        var bcc_recipients = this.bcc_row.recipients ();
        app?.contacts.remember_recipients (to_recipients, account);
        app?.contacts.remember_recipients (cc_recipients, account);
        app?.contacts.remember_recipients (bcc_recipients, account);

        this.force_close = true;
        persist_size ();
        close ();
        store.request_send_now ();
        app?.show_send_toast (_("Queued in Outbox"));
    }

    private async void replace_editing_draft () {
        yield finish_editing_draft (null, null, null);
    }

    private async void finish_editing_draft (Account? account, Message? replacement, Folder? replacement_folder) {
        if (replacement != null) {
            this.editing_draft = replacement;
            this.editing_draft_folder = replacement_folder ?? this.editing_draft_folder;
            this.editing_draft_account = account ?? this.editing_draft_account ?? selected_account ();
            return;
        }

        var draft = this.editing_draft;
        var folder = this.editing_draft_folder;
        var owner = account ?? this.editing_draft_account ?? selected_account ();
        if (draft != null && folder != null && owner != null
            && draft.uid != null && draft.uid.length > 0) {
            try {
                /* Server-side purge — local-only delete left Drafts full on M365. */
                yield this.session.delete_message (owner, folder, draft.uid, null);
            } catch (Error e) {
                warning ("Could not remove draft: %s", e.message);
                try {
                    yield this.session.delete_message_local (owner, folder, draft.uid);
                } catch (Error local_error) {
                    warning ("Could not remove draft locally: %s", local_error.message);
                }
            }
        }

        this.editing_draft = null;
        this.editing_draft_folder = null;
        this.editing_draft_account = null;
    }

    private Gtk.Widget build_toolbar () {
        var bar = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6) {
            hexpand = true,
            vexpand = false,
            valign = Gtk.Align.CENTER,
        };
        bar.add_css_class ("compose-toolbar");

        this.font_drop = build_font_drop ();
        this.font_drop.add_css_class ("compose-font-drop");
        this.font_drop.valign = Gtk.Align.CENTER;
        this.font_drop.vexpand = false;
        this.font_drop.tooltip_text = _("Font");
        this.font_drop.enable_search = true;
        this.font_drop.notify["selected"].connect (() => {
            if (!this.toolbar_live)
                return;
            var index = this.font_drop.selected;
            if (index < this.font_families.length)
                this.body_view.apply_font (this.font_families[index]);
        });

        this.size_drop = new Gtk.DropDown.from_strings ({
            _("Small"),
            _("Normal"),
            _("Large"),
            _("Huge"),
        });
        this.size_drop.add_css_class ("compose-size-drop");
        this.size_drop.selected = 1;
        this.size_drop.valign = Gtk.Align.CENTER;
        this.size_drop.vexpand = false;
        this.size_drop.tooltip_text = _("Font size");
        this.size_drop.notify["selected"].connect (() => {
            if (!this.toolbar_live)
                return;
            string[] sizes = { "2", "3", "4", "6" };
            var index = this.size_drop.selected;
            if (index < sizes.length)
                this.body_view.apply_size (sizes[index]);
        });

        this.body_view.format_state_changed.connect (on_format_state_changed);

        bar.append (this.font_drop);
        bar.append (this.size_drop);

        var formats = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 4) {
            hexpand = true,
            vexpand = false,
            valign = Gtk.Align.CENTER,
        };
        formats.append (format_style_menu_button ());
        formats.append (color_menu_button (false));
        formats.append (color_menu_button (true));
        formats.append (command_button (
            "view-list-bullet-symbolic",
            _("Bullet list (Tab indents, Shift+Tab outdents)"),
            "InsertUnorderedList"
        ));
        formats.append (command_button (
            "view-list-ordered-symbolic",
            _("Numbered list (Tab indents, Shift+Tab outdents)"),
            "InsertOrderedList"
        ));
        formats.append (command_button ("format-indent-less-symbolic", _("Decrease Indent"), "Outdent"));
        formats.append (command_button ("format-indent-more-symbolic", _("Increase Indent"), "Indent"));
        formats.append (emoji_button ());
        formats.append (icon_action_button ("insert-link-symbolic", _("Insert Link"), () => prompt_edit_link.begin ()));
        formats.append (icon_action_button ("image-x-generic-symbolic", _("Insert Image"), () => prompt_insert_image.begin ()));
        formats.append (this.body_view.create_image_size_drop (() => this.toolbar_live));
        bar.append (formats);

        var attach = new Gtk.Button.from_icon_name (Utils.icon ("mail-attachment-symbolic")) {
            valign = Gtk.Align.CENTER,
            tooltip_text = _("Attach file"),
        };
        attach.add_css_class ("flat");
        attach.clicked.connect (() => attach_files.begin ());
        bar.append (attach);

        this.priority_toggle = new Gtk.ToggleButton () {
            icon_name = Utils.icon ("mail-mark-important-symbolic"),
            valign = Gtk.Align.CENTER,
            tooltip_text = _("High priority"),
            active = this.initial_high_priority,
        };
        this.priority_toggle.add_css_class ("flat");
        this.priority_toggle.add_css_class ("compose-priority-toggle");
        this.priority_toggle.toggled.connect (() => {
            this.priority_toggle.tooltip_text = this.priority_toggle.active
                ? _("High priority (on)")
                : _("High priority");
        });
        if (this.priority_toggle.active)
            this.priority_toggle.tooltip_text = _("High priority (on)");
        bar.append (this.priority_toggle);

        var bcc = new Gtk.ToggleButton () {
            label = _("Bcc"),
            valign = Gtk.Align.CENTER,
            tooltip_text = _("Show Bcc"),
            active = this.bcc_row.visible,
        };
        bcc.add_css_class ("flat");
        bcc.toggled.connect (() => {
            this.bcc_row.visible = bcc.active;
            if (bcc.active)
                this.bcc_row.grab_focus ();
        });
        bar.append (bcc);

        return bar;
    }

    private Gtk.Widget build_from_row (Gtk.StringList from_model, uint selected_index) {
        var row = new Adw.PreferencesRow () {
            activatable = false,
        };
        row.add_css_class ("compose-from-row");

        var box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8) {
            margin_start = 12,
            margin_end = 12,
            margin_top = 6,
            margin_bottom = 6,
            hexpand = true,
            valign = Gtk.Align.CENTER,
        };

        var from_label = new Gtk.Label (_("From")) {
            xalign = 0,
            width_chars = 3,
            valign = Gtk.Align.CENTER,
            use_markup = false,
        };
        from_label.add_css_class ("dim-label");
        from_label.add_css_class ("caption");

        Gtk.Widget identity;
        if (this.accounts.length > 1) {
            this.from_drop = new Gtk.DropDown (from_model, null) {
                hexpand = true,
                halign = Gtk.Align.FILL,
                valign = Gtk.Align.CENTER,
                vexpand = false,
                selected = selected_index,
                tooltip_text = _("From"),
                enable_search = this.accounts.length > 6,
            };
            this.from_drop.add_css_class ("compose-from-identity");
            this.from_drop.factory = ellipsize_string_factory ();
            this.from_drop.notify["selected"].connect (update_send_sensitive);
            this.from_drop.notify["selected"].connect (on_from_account_changed);
            identity = this.from_drop;
        } else {
            var text = from_model.get_n_items () > 0 ? from_model.get_string (0) : "";
            var identity_label = new Gtk.Label (text) {
                xalign = 0,
                hexpand = true,
                ellipsize = Pango.EllipsizeMode.END,
                single_line_mode = true,
                selectable = false,
                valign = Gtk.Align.CENTER,
                tooltip_text = text,
            };
            identity_label.add_css_class ("compose-from-identity");
            identity = identity_label;
        }

        var signature_label = new Gtk.Label (_("Signature")) {
            xalign = 0,
            valign = Gtk.Align.CENTER,
            use_markup = false,
        };
        signature_label.add_css_class ("dim-label");
        signature_label.add_css_class ("caption");

        this.signature_drop.hexpand = false;
        this.signature_drop.halign = Gtk.Align.FILL;
        this.signature_drop.width_request = 180;

        var identity_side = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8) {
            hexpand = true,
            halign = Gtk.Align.FILL,
            valign = Gtk.Align.CENTER,
        };
        identity_side.append (from_label);
        identity_side.append (identity);

        var signature_side = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8) {
            hexpand = false,
            halign = Gtk.Align.END,
            valign = Gtk.Align.CENTER,
        };
        signature_side.append (signature_label);
        signature_side.append (this.signature_drop);

        var split = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 12) {
            hexpand = true,
            valign = Gtk.Align.CENTER,
        };
        split.append (identity_side);
        split.append (signature_side);
        box.append (split);

        row.child = box;
        return row;
    }

    private static Gtk.ListItemFactory ellipsize_string_factory () {
        var factory = new Gtk.SignalListItemFactory ();
        factory.setup.connect ((item) => {
            var list_item = (Gtk.ListItem) item;
            list_item.child = new Gtk.Label ("") {
                xalign = 0,
                hexpand = true,
                ellipsize = Pango.EllipsizeMode.END,
                single_line_mode = true,
            };
        });
        factory.bind.connect ((item) => {
            var list_item = (Gtk.ListItem) item;
            var label = (Gtk.Label) list_item.child;
            var value = list_item.item as Gtk.StringObject;
            label.label = value != null ? value.string : "";
        });
        return factory;
    }

    private Gtk.Button command_button (string icon, string tooltip, string command) {
        return icon_action_button (icon, tooltip, () => this.body_view.apply_command (command));
    }

    private Gtk.Widget format_style_menu_button () {
        /* Rebuild the four toggles every time the popover opens, with active
         * already set from the last fmt| snapshot. Updating ToggleButtons
         * while the popover is closed does not stick; constructing them
         * mapped with the right active does (same as the old always-visible
         * toolbar toggles). */
        this.format_style_box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 4) {
            margin_start = 6,
            margin_end = 6,
            margin_top = 6,
            margin_bottom = 6,
        };
        this.format_style_box.add_css_class ("compose-format-actions");

        this.format_style_popover = new Gtk.Popover () {
            autohide = true,
            has_arrow = true,
            position = Gtk.PositionType.BOTTOM,
            child = this.format_style_box,
        };
        this.format_style_popover.add_css_class ("compose-format-popover");
        this.format_style_popover.notify["visible"].connect (() => {
            if (this.format_style_popover.visible) {
                this.format_style_open = true;
                /* Pull a fresh measurement from the editor (via savedRange)
                 * then rebuild toggles. The Vala fmt| cache alone is not
                 * trustworthy across popover close/open. */
                open_format_style_popover.begin ();
            } else {
                this.format_style_open = false;
            }
        });

        var button = new Gtk.MenuButton () {
            valign = Gtk.Align.CENTER,
            tooltip_text = _("Text Style"),
            icon_name = Utils.icon ("format-text-rich-symbolic"),
            popover = this.format_style_popover,
            always_show_arrow = false,
            direction = Gtk.ArrowType.DOWN,
            focus_on_click = false,
        };
        button.add_css_class ("flat");
        button.add_css_class ("compose-format-menu");
        rebuild_format_style_toggles ();
        return button;
    }

    private async void open_format_style_popover () {
        try {
            string bold;
            string italic;
            string underline;
            string strike;
            if (yield this.body_view.pull_format_state (out bold, out italic, out underline, out strike)) {
                this.format_bold = bold;
                this.format_italic = italic;
                this.format_underline = underline;
                this.format_strike = strike;
            }
        } catch (Error e) {
            debug ("Could not pull compose format state: %s", e.message);
        }
        if (this.format_style_open)
            rebuild_format_style_toggles ();
    }

    private void rebuild_format_style_toggles () {
        Gtk.Widget? child = this.format_style_box.get_first_child ();
        while (child != null) {
            var next = child.get_next_sibling ();
            this.format_style_box.remove (child);
            child = next;
        }

        this.bold_toggle = make_format_style_toggle (
            "format-text-bold-symbolic", _("Bold"), "Bold", this.format_bold);
        this.italic_toggle = make_format_style_toggle (
            "format-text-italic-symbolic", _("Italic"), "Italic", this.format_italic);
        this.underline_toggle = make_format_style_toggle (
            "format-text-underline-symbolic", _("Underline"), "Underline", this.format_underline);
        this.strike_toggle = make_format_style_toggle (
            "format-text-strikethrough-symbolic", _("Strikethrough"), "Strikethrough", this.format_strike);
        this.format_style_box.append (this.bold_toggle);
        this.format_style_box.append (this.italic_toggle);
        this.format_style_box.append (this.underline_toggle);
        this.format_style_box.append (this.strike_toggle);
    }

    private Gtk.ToggleButton make_format_style_toggle (
        string icon,
        string tooltip,
        string command,
        string state
    ) {
        var button = new Gtk.ToggleButton () {
            icon_name = Utils.icon (icon),
            valign = Gtk.Align.CENTER,
            tooltip_text = tooltip,
            focus_on_click = false,
            active = state == "1",
        };
        button.add_css_class ("flat");
        if (state == "m")
            button.add_css_class ("compose-format-mixed");
        button.toggled.connect (() => {
            if (!this.toolbar_live)
                return;
            this.body_view.apply_command (command);
        });
        return button;
    }

    private void sync_format_style_toggles () {
        if (!this.format_style_open)
            return;
        suppress_toolbar_commands ();
        if (this.bold_toggle != null)
            ComposeHtmlView.apply_format_toggle (this.bold_toggle, this.format_bold);
        if (this.italic_toggle != null)
            ComposeHtmlView.apply_format_toggle (this.italic_toggle, this.format_italic);
        if (this.underline_toggle != null)
            ComposeHtmlView.apply_format_toggle (this.underline_toggle, this.format_underline);
        if (this.strike_toggle != null)
            ComposeHtmlView.apply_format_toggle (this.strike_toggle, this.format_strike);
    }

    private Gtk.Button icon_action_button (string icon, string tooltip, owned FormatToolbar.VoidFunc action) {
        var button = new Gtk.Button.from_icon_name (Utils.icon (icon)) {
            valign = Gtk.Align.CENTER,
            tooltip_text = tooltip,
            focus_on_click = false,
        };
        button.add_css_class ("flat");
        button.clicked.connect (() => action ());
        return button;
    }

    private Gtk.Widget emoji_button () {
        var chooser = new Gtk.EmojiChooser ();
        var button = new Gtk.MenuButton () {
            valign = Gtk.Align.CENTER,
            tooltip_text = _("Insert Emoji"),
            icon_name = Utils.icon ("face-smile-symbolic"),
            popover = chooser,
            always_show_arrow = false,
            direction = Gtk.ArrowType.DOWN,
            focus_on_click = false,
        };
        button.add_css_class ("flat");
        button.add_css_class ("compose-format-menu");
        chooser.emoji_picked.connect ((text) => this.body_view.insert_text (text));
        return button;
    }

    private Gtk.Widget color_menu_button (bool highlight) {
        var popover = new Gtk.Popover ();
        popover.add_css_class ("compose-color-popover");
        var button = new Gtk.MenuButton () {
            valign = Gtk.Align.CENTER,
            tooltip_text = highlight ? _("Highlight") : _("Text Color"),
            popover = popover,
            always_show_arrow = false,
            direction = Gtk.ArrowType.DOWN,
            focus_on_click = false,
        };
        button.add_css_class ("flat");
        button.add_css_class ("compose-format-menu");
        if (highlight) {
            var glyph = new Gtk.Label ("A");
            glyph.add_css_class ("compose-highlight-glyph");
            button.child = glyph;
        } else {
            button.icon_name = Utils.icon ("color-select-symbolic");
        }

        popover.child = build_color_palette (highlight, popover);
        return button;
    }

    private Gtk.Widget build_color_palette (bool highlight, Gtk.Popover popover) {
        var grid = new Gtk.Grid () {
            column_spacing = 6,
            row_spacing = 6,
            margin_start = 8,
            margin_end = 8,
            margin_top = 8,
            margin_bottom = 8,
        };

        var none = palette_icon_button (
            highlight ? _("No Highlight") : _("Default Color"),
            "edit-clear-symbolic"
        );
        none.clicked.connect (() => {
            popover.popdown ();
            if (highlight)
                this.body_view.apply_highlight ("");
            else
                this.body_view.apply_color ("");
        });
        grid.attach (none, 0, 0, 1, 1);

        string[] colors;
        string[] names;
        if (highlight) {
            colors = { "#f8e45c", "#8ff0a4", "#99c1f1", "#dc8add", "#ffbe6f", "#ffffff" };
            names = { _("Yellow"), _("Green"), _("Blue"), _("Pink"), _("Orange"), _("White") };
        } else {
            colors = {
                "#1c1c1c", "#5e5c64", "#c01c28", "#e66100", "#e5a50a",
                "#26a269", "#1c71d8", "#813d9c", "#ffffff"
            };
            names = {
                _("Black"), _("Gray"), _("Red"), _("Orange"), _("Gold"),
                _("Green"), _("Blue"), _("Purple"), _("White")
            };
        }

        for (int i = 0; i < colors.length; i++) {
            var swatch = color_swatch (colors[i], names[i]);
            connect_palette_color (swatch, popover, highlight, colors[i]);
            var slot = i + 1;
            grid.attach (swatch, slot % 5, slot / 5, 1, 1);
        }

        var custom = palette_icon_button (_("Custom Color…"), "color-select-symbolic");
        custom.clicked.connect (() => {
            popover.popdown ();
            pick_custom_color.begin (highlight);
        });
        var custom_slot = colors.length + 1;
        grid.attach (custom, custom_slot % 5, custom_slot / 5, 1, 1);
        return grid;
    }

    private void connect_palette_color (Gtk.Button swatch, Gtk.Popover popover, bool highlight, string hex) {
        swatch.clicked.connect (() => {
            popover.popdown ();
            if (highlight)
                this.body_view.apply_highlight (hex);
            else
                this.body_view.apply_color (hex);
        });
    }

    private static Gtk.Button palette_icon_button (string tooltip, string icon) {
        var button = new Gtk.Button.from_icon_name (icon) {
            tooltip_text = tooltip,
            width_request = 28,
            height_request = 28,
            focus_on_click = false,
            valign = Gtk.Align.CENTER,
            halign = Gtk.Align.CENTER,
        };
        button.add_css_class ("flat");
        button.add_css_class ("compose-color-swatch");
        return button;
    }

    private static Gtk.Button color_swatch (string hex, string tooltip) {
        var button = new Gtk.Button () {
            tooltip_text = tooltip,
            width_request = 28,
            height_request = 28,
            focus_on_click = false,
            valign = Gtk.Align.CENTER,
            halign = Gtk.Align.CENTER,
        };
        button.add_css_class ("compose-color-swatch");
        button.add_css_class ("c-%s".printf (hex.substring (1).down ()));
        return button;
    }

    private async void pick_custom_color (bool highlight) {
        var dialog = new Gtk.ColorDialog () {
            title = highlight ? _("Highlight") : _("Text Color"),
            modal = true,
            with_alpha = false,
        };
        try {
            var rgba = yield dialog.choose_rgba (this, null, null);
            if (rgba == null)
                return;
            var hex = "#%02x%02x%02x".printf (
                (uint) (rgba.red * 255.0 + 0.5),
                (uint) (rgba.green * 255.0 + 0.5),
                (uint) (rgba.blue * 255.0 + 0.5)
            );
            if (highlight)
                this.body_view.apply_highlight (hex);
            else
                this.body_view.apply_color (hex);
        } catch (Error e) {
            if (!(e is Gtk.DialogError.DISMISSED) && !(e is IOError.CANCELLED))
                debug ("Could not pick compose color: %s", e.message);
        }
    }

    private Gtk.DropDown build_font_drop () {
        var labels = new Gtk.StringList (null);
        this.font_families = new GenericArray<string> ();
        append_font (labels, _("Sans Serif"), "sans-serif");
        append_font (labels, _("Serif"), "serif");
        append_font (labels, _("Monospace"), "monospace");

        var installed = installed_font_names ();
        string[] catalog = {
            "Adwaita Sans",
            "Adwaita Mono",
            "Arial",
            "Caladea",
            "Calibri",
            "Cambria",
            "Cantarell",
            "Carlito",
            "Comfortaa",
            "Comic Sans MS",
            "Consolas",
            "Courier New",
            "DejaVu Sans",
            "DejaVu Sans Mono",
            "DejaVu Serif",
            "FreeMono",
            "FreeSans",
            "FreeSerif",
            "Georgia",
            "IBM Plex Sans",
            "Inter",
            "Liberation Mono",
            "Liberation Sans",
            "Liberation Serif",
            "Noto Sans",
            "Noto Serif",
            "Source Code Pro",
            "Source Sans 3",
            "Tahoma",
            "Times New Roman",
            "Trebuchet MS",
            "Ubuntu",
            "Verdana",
        };

        var extra = new GenericArray<string> ();
        foreach (var family in catalog) {
            if (installed.contains (family.down ()))
                extra.add (family);
        }
        extra.sort ((a, b) => a.collate (b));
        for (uint i = 0; i < extra.length; i++)
            append_font (labels, extra[i], extra[i]);

        return new Gtk.DropDown (labels, null);
    }

    private void append_font (Gtk.StringList labels, string label, string family) {
        labels.append (label);
        this.font_families.add (family);
    }

    private void suppress_toolbar_commands () {
        /* Gtk.DropDown may emit notify::selected after we return; keep
         * apply_font/apply_size blocked until the next idle so caret moves
         * do not re-wrap the selection in <font> tags. */
        this.toolbar_live = false;
        if (this.toolbar_live_idle != 0)
            Source.remove (this.toolbar_live_idle);
        this.toolbar_live_idle = Idle.add (() => {
            this.toolbar_live_idle = 0;
            this.toolbar_live = true;
            return Source.REMOVE;
        });
    }

    private void on_format_state_changed (
        string font,
        string size,
        string bold,
        string italic,
        string underline,
        string strike
    ) {
        suppress_toolbar_commands ();
        var font_index = ComposeHtmlView.font_family_index (this.font_families, font);
        var font_sel = font_index >= 0
            ? (uint) font_index
            : Gtk.INVALID_LIST_POSITION;
        if (this.font_drop.selected != font_sel)
            this.font_drop.selected = font_sel;
        var size_index = ComposeHtmlView.font_size_index (size);
        var size_sel = size_index >= 0
            ? (uint) size_index
            : Gtk.INVALID_LIST_POSITION;
        if (this.size_drop.selected != size_sel)
            this.size_drop.selected = size_sel;
        this.format_bold = bold;
        this.format_italic = italic;
        this.format_underline = underline;
        this.format_strike = strike;
        sync_format_style_toggles ();
    }

    private GenericSet<string> installed_font_names () {
        var names = new GenericSet<string> (str_hash, str_equal);
        Pango.FontFamily[] families;
        get_pango_context ().list_families (out families);
        foreach (unowned var family in families) {
            unowned string name = family.get_name ();
            if (name != null && name.length > 0)
                names.add (name.down ());
        }
        return names;
    }

    private void reload_signature_model () {
        this.signatures = load_signatures ();
        var names = new Gtk.StringList (null);
        names.append (_("None"));
        var last = "";
        var account = selected_account ();
        if (account != null)
            last = this.signature_store.default_name (account.signature_key);
        uint selected = 0;
        for (uint i = 0; i < this.signatures.length; i++) {
            names.append (this.signatures[i].name);
            if (last.length > 0 && this.signatures[i].name == last)
                selected = i + 1;
        }

        this.rebuilding_signatures = true;
        this.signature_drop.model = names;
        this.signature_drop.selected = selected;
        this.signature_index = selected;
        this.rebuilding_signatures = false;
    }

    private GenericArray<MailSignature> load_signatures () {
        var account = selected_account ();
        if (account == null)
            return new GenericArray<MailSignature> ();
        return this.signature_store.list (account.signature_key);
    }

    private void on_from_account_changed () {
        sync_prefer_account ();
        reload_signature_model ();
        if (this.toolbar_live)
            apply_selected_signature.begin ();
    }

    private void sync_prefer_account () {
        var account = selected_account ();
        this.to_row.set_prefer_account (account);
        this.cc_row.set_prefer_account (account);
        this.bcc_row.set_prefer_account (account);
    }

    private void on_signature_selected () {
        if (this.rebuilding_signatures)
            return;

        var selected = this.signature_drop.selected;
        if (selected == Gtk.INVALID_LIST_POSITION)
            return;

        this.signature_index = selected;
        if (this.toolbar_live)
            apply_selected_signature.begin ();
    }

    private async void apply_selected_signature () {
        string html = "";
        if (this.signature_index > 0 && this.signature_index <= this.signatures.length)
            html = this.signatures[this.signature_index - 1].compose_html ();
        try {
            yield this.body_view.set_signature_html (html);
            this.body_mutated = true;
        } catch (Error e) {
            debug ("Could not apply signature: %s", e.message);
        }
    }

    private async void prompt_insert_image () {
        yield ComposeExtras.prompt_insert_image (this, this.body_view);
        this.body_mutated = true;
    }

    private async void prompt_edit_link () {
        yield ComposeExtras.prompt_edit_link (this, this.body_view);
    }

    private async void attach_files () {
        var dialog = new Gtk.FileDialog () {
            title = _("Attach Files"),
        };

        try {
            var files = yield dialog.open_multiple (this, null);
            for (uint i = 0; i < files.get_n_items (); i++) {
                var file = files.get_item (i) as File;
                if (file != null)
                    yield add_attachment_file (file);
            }
        } catch (Error e) {
            if (e is IOError.CANCELLED || e is Gtk.DialogError.DISMISSED)
                return;
            this.toast_overlay.add_toast (new Adw.Toast (e.message) {
                timeout = 4,
            });
        }
    }

    private async void add_attachment_file (File file) {
        try {
            var info = yield file.query_info_async (
                FileAttribute.STANDARD_DISPLAY_NAME + "," +
                FileAttribute.STANDARD_CONTENT_TYPE + "," +
                FileAttribute.STANDARD_SIZE + "," +
                FileAttribute.STANDARD_TYPE,
                FileQueryInfoFlags.NONE,
                Priority.DEFAULT,
                null
            );
            if (is_folder_info (info)) {
                show_compose_toast (_("Folders cannot be attached."));
                return;
            }
            if (info.get_size () > MAX_ATTACHMENT_BYTES) {
                show_compose_toast (too_large_message (info.get_display_name ()), 6);
                return;
            }

            string? etag;
            var bytes = yield file.load_bytes_async (null, out etag);
            if (bytes.get_size () > MAX_ATTACHMENT_BYTES) {
                show_compose_toast (too_large_message (info.get_display_name ()), 6);
                return;
            }

            bool uncertain;
            unowned uint8[] data = bytes.get_data ();
            var mime = ContentType.guess (info.get_display_name (), data, out uncertain);
            if (mime == null || mime.length == 0)
                mime = info.get_content_type () ?? "application/octet-stream";

            this.attachments.add (new Attachment () {
                filename = info.get_display_name (),
                mime_type = mime,
                data = bytes,
                file = file,
            });
            refresh_attachment_chips ();
        } catch (Error e) {
            show_compose_toast (
                _("Could not attach “%s”.").printf (file.get_basename () ?? file.get_uri ())
            );
        }
    }

    private void add_file_drop_target (Gtk.Widget widget) {
        var target = new Gtk.DropTarget (Type.INVALID, Gdk.DragAction.COPY);
        target.set_gtypes ({ typeof (Gdk.FileList), typeof (File) });
        target.propagation_phase = Gtk.PropagationPhase.CAPTURE;
        target.accept.connect (compose_drop_is_external);
        target.drop.connect ((value, x, y) => {
            var files = compose_usable_drop_files (value);
            if (files.length == 0)
                return false;
            handle_dropped_files.begin (files);
            return true;
        });
        widget.add_controller (target);
    }

    private async void handle_dropped_files (GenericArray<File> files) {
        var accepted = new GenericArray<File> ();
        var infos = new GenericArray<FileInfo> ();
        var oversized = 0;
        string? oversized_name = null;
        var had_folder = false;

        for (uint i = 0; i < files.length; i++) {
            var file = files[i];
            if (!claim_drop (file))
                continue;

            FileInfo info;
            try {
                info = yield file.query_info_async (
                    FileAttribute.STANDARD_DISPLAY_NAME + "," +
                    FileAttribute.STANDARD_CONTENT_TYPE + "," +
                    FileAttribute.STANDARD_SIZE + "," +
                    FileAttribute.STANDARD_TYPE,
                    FileQueryInfoFlags.NONE,
                    Priority.DEFAULT,
                    null
                );
            } catch (Error e) {
                continue;
            }

            if (is_folder_info (info)) {
                had_folder = true;
                continue;
            }
            if (info.get_size () > MAX_ATTACHMENT_BYTES) {
                oversized++;
                oversized_name = info.get_display_name ();
                continue;
            }

            accepted.add (file);
            infos.add (info);
        }

        if (had_folder)
            show_compose_toast (_("Folders cannot be attached."));
        if (oversized == 1 && oversized_name != null)
            show_compose_toast (too_large_message (oversized_name), 6);
        else if (oversized > 1)
            show_compose_toast (too_large_message_many (oversized), 6);

        if (accepted.length == 0)
            return;

        if (accepted.length == 1 && is_jpeg_or_png (infos[0])) {
            yield prompt_image_drop (accepted[0], infos[0]);
            return;
        }

        for (uint i = 0; i < accepted.length; i++)
            yield add_attachment_file (accepted[i]);
    }

    private async void prompt_image_drop (File file, FileInfo info) {
        var dialog = new Adw.AlertDialog (
            _("Attach or insert this image?"),
            _("“%s” can be attached to the message or placed in the body.").printf (info.get_display_name ())
        );
        dialog.add_response ("cancel", _("Cancel"));
        dialog.add_response ("attach", _("Attach"));
        dialog.add_response ("insert", _("Insert"));
        dialog.set_response_appearance ("insert", Adw.ResponseAppearance.SUGGESTED);
        dialog.default_response = "insert";
        dialog.close_response = "cancel";

        var response = yield dialog.choose (this, null);
        if (response == "attach")
            yield add_attachment_file (file);
        else if (response == "insert")
            yield insert_inline_image (file, info);
    }

    private async void insert_inline_image (File file, FileInfo info) {
        try {
            string? etag;
            var bytes = yield file.load_bytes_async (null, out etag);
            if (bytes.get_size () > MAX_ATTACHMENT_BYTES) {
                show_compose_toast (too_large_message (info.get_display_name ()), 6);
                return;
            }

            bool uncertain;
            unowned uint8[] data = bytes.get_data ();
            var mime = ContentType.guess (info.get_display_name (), data, out uncertain);
            if (mime == null || mime.length == 0)
                mime = info.get_content_type ();
            if (mime != null && mime.length > 0)
                mime = ContentType.get_mime_type (mime) ?? mime;
            if (mime == null || mime.length == 0 || !(ContentType.is_a (mime, "image/jpeg") || ContentType.is_a (mime, "image/png"))) {
                var name = info.get_display_name ().down ();
                mime = name.has_suffix (".png") ? "image/png" : "image/jpeg";
            }

            var shrunk = this.body_view.insert_image (bytes, mime, info.get_display_name ());
            this.body_mutated = true;
            if (shrunk)
                show_compose_toast (_("The image was resized to stay under 2 MB."), 4);
        } catch (Error e) {
            show_compose_toast (
                _("Could not insert “%s”.").printf (info.get_display_name ())
            );
        }
    }

    private bool claim_drop (File file) {
        var key = file.get_uri ();
        if (key == null || key.length == 0)
            key = file.get_path () ?? file.get_basename () ?? "";
        if (key.length == 0)
            return true;
        if (this.recent_drops.contains (key))
            return false;

        this.recent_drops.set (key, 1);
        var captured = key;
        Timeout.add (800, () => {
            this.recent_drops.remove (captured);
            return Source.REMOVE;
        });
        return true;
    }

    private void show_compose_toast (string message, uint timeout = 4) {
        this.toast_overlay.add_toast (new Adw.Toast (message) {
            timeout = timeout,
        });
    }

    private static string too_large_message (string filename) {
        return _("“%s” is too large to attach. Use a file transfer service and send the link instead.").printf (filename);
    }

    private static string too_large_message_many (uint count) {
        return _("%u files are too large to attach. Use a file transfer service and send the links instead.").printf (count);
    }

    private static bool is_folder_info (FileInfo info) {
        var type = info.get_file_type ();
        return type == FileType.DIRECTORY || type == FileType.MOUNTABLE;
    }

    private static bool is_jpeg_or_png (FileInfo info) {
        var name = info.get_display_name ().down ();
        if (name.has_suffix (".jpg") || name.has_suffix (".jpeg") || name.has_suffix (".png"))
            return true;

        var content = info.get_content_type ();
        if (content == null || content.length == 0)
            return false;

        return ContentType.is_a (content, "image/jpeg") || ContentType.is_a (content, "image/png");
    }

    private void refresh_attachment_chips () {
        Gtk.Widget? child = this.attachments_box.get_first_child ();
        while (child != null) {
            var next = child.get_next_sibling ();
            this.attachments_box.remove (child);
            child = next;
        }

        for (uint i = 0; i < this.attachments.length; i++)
            append_attachment_chip (this.attachments[i]);

        this.attachments_box.visible = this.attachments.length > 0;
    }

    private void append_attachment_chip (Attachment attachment) {
        var chip = new AttachmentChip (attachment, true);
        chip.removed.connect (() => {
            this.attachments.remove (attachment);
            refresh_attachment_chips ();
        });
        this.attachments_box.append (chip);
        exclude_from_tab_chain (chip);
    }

    private void skip_toolbar_on_tab (Gtk.Widget field) {
        var keys = new Gtk.EventControllerKey ();
        keys.set_propagation_phase (Gtk.PropagationPhase.CAPTURE);
        keys.key_pressed.connect ((keyval, keycode, state) => {
            if (keyval != Gdk.Key.Tab)
                return false;
            var mods = state & Gtk.accelerator_get_default_mod_mask ();
            if (mods != 0)
                return false;
            this.body_view.grab_focus ();
            return true;
        });
        field.add_controller (keys);
    }

    private static void exclude_from_tab_chain (Gtk.Widget widget) {
        if (widget is Gtk.Popover)
            return;

        widget.focusable = false;
        widget.focus_on_click = false;
        for (var child = widget.get_first_child (); child != null; child = child.get_next_sibling ())
            exclude_from_tab_chain (child);
    }
}

public class Mail.ComposeHtmlView : Gtk.Box {
    private const int64 MAX_INLINE_IMAGE_BYTES = 2 * 1024 * 1024;
    private const int INLINE_SMALL_WIDTH = 160;
    private const int INLINE_MEDIUM_WIDTH = 320;

    private WebKit.NetworkSession network_session;
    private WebKit.WebView webview;
    /* Set once the editor document is loaded. Cleared when the window is
     * destroyed so the compose renderer exits with the reply. */
    private bool web_renderer_used;
    private Gtk.Stack stack;
    private SimpleAction image_size_small;
    private SimpleAction image_size_medium;
    private SimpleAction image_size_original;
    private SimpleAction image_delete;
    private SimpleAction unlink_action;
    private SimpleAction link_action;
    private SimpleAction learn_spelling;
    private SimpleAction paste_action;
    private SimpleAction paste_match_style;
    private string[] spell_langs = {};
    private HashTable<string, StoredInlineImage> inline_images = new HashTable<string, StoredInlineImage> (str_hash, str_equal);
    private uint image_serial;
    private string? current_image_id;
    private bool loaded;
    private bool focus_editor;
    private bool spell_ready;
    private SourceFunc? loaded_callback;

    public signal void image_selection_changed (string? id, string size);
    public signal void inline_image_presence_changed (bool present);
    public signal void content_changed ();
    public signal void send_requested ();
    public signal void format_state_changed (
        string font,
        string size,
        string bold,
        string italic,
        string underline,
        string strike
    );

    private class StoredInlineImage {
        public string id;
        public string alt;
        public string mime;
        public Bytes original;
        public Gdk.Pixbuf pixbuf;
    }

    private class EncodedInline {
        public Bytes bytes;
        public string mime;
        public Gdk.Pixbuf pixbuf;
    }

    public signal void ready ();
    public signal void files_dropped (GenericArray<File> files);

    public ComposeHtmlView (
        MessageContent? quoted,
        bool forward_quote,
        bool focus_editor = true,
        bool resend = false,
        string signature_html = "",
        string? initial_html = null,
        string content_policy_meta = Utils.content_policy_meta (true)
    ) {
        Object (orientation: Gtk.Orientation.VERTICAL, spacing: 0);
        hexpand = true;
        vexpand = true;
        add_css_class ("compose-body");
        this.focus_editor = focus_editor;

        var settings = new WebKit.Settings () {
            enable_javascript = true,
            enable_javascript_markup = false,
            javascript_can_open_windows_automatically = false,
            javascript_can_access_clipboard = false,
            allow_modal_dialogs = false,
            enable_html5_database = false,
            enable_html5_local_storage = false,
            enable_page_cache = false,
            auto_load_images = true,
        };
        MessageReader.prefer_one_web_process (settings);

        this.network_session = new WebKit.NetworkSession.ephemeral ();
        MessageReader.ensure_inline_image_scheme ();
        this.webview = (WebKit.WebView) Object.new (typeof (WebKit.WebView),
            "network-session", this.network_session,
            "settings", settings,
            "hexpand", true,
            "vexpand", true
        );
        var manager = this.webview.get_user_content_manager ();
        manager.script_message_received.connect (on_script_message);
        /* NULL is the page's own world, where the editor helpers run. An
         * empty name is a separate, isolated world: the page never saw
         * window.webkit, so selection, image and format updates were lost. */
        if (!manager.register_script_message_handler ("compose", null))
            warning ("Could not register compose script message handler");
        this.webview.add_css_class ("compose-body");
        this.webview.decide_policy.connect (on_decide_policy);
        this.webview.load_changed.connect (on_load_changed);
        this.webview.context_menu.connect (on_context_menu);
        /* Spell checking waits until the editor is focused so WebKit/Hunspell
         * setup does not compete with the first paint and keystrokes. */
        var focus = new Gtk.EventControllerFocus ();
        focus.enter.connect (() => ensure_spell_checking ());
        this.webview.add_controller (focus);
        add_editing_shortcuts ();
        add_file_drop_target ();
        add_image_size_actions ();
        sync_compose_chrome ();
        this.webview.realize.connect (sync_compose_chrome);
        Adw.StyleManager.get_default ().notify["dark"].connect (sync_compose_chrome);

        var placeholder = new Gtk.Box (Gtk.Orientation.VERTICAL, 0) {
            hexpand = true,
            vexpand = true,
        };
        placeholder.add_css_class ("compose-body-placeholder");

        this.stack = new Gtk.Stack () {
            hexpand = true,
            vexpand = true,
            transition_type = Gtk.StackTransitionType.NONE,
        };
        this.stack.add_css_class ("compose-body-stack");
        this.stack.add_named (placeholder, "loading");
        this.stack.add_named (this.webview, "body");
        append (this.stack);
        this.webview.load_html (
            build_document (
                quoted,
                forward_quote,
                resend,
                signature_html,
                initial_html,
                content_policy_meta
            ),
            "about:blank"
        );
        this.web_renderer_used = true;
    }

    public override void dispose () {
        release_web_renderer ();
        base.dispose ();
    }

    private void release_web_renderer () {
        if (!this.web_renderer_used)
            return;
        this.web_renderer_used = false;
        this.webview.terminate_web_process ();
    }

    private void add_file_drop_target () {
        var target = new Gtk.DropTarget (Type.INVALID, Gdk.DragAction.COPY);
        target.set_gtypes ({ typeof (Gdk.FileList), typeof (File) });
        target.propagation_phase = Gtk.PropagationPhase.CAPTURE;
        target.accept.connect (compose_drop_is_external);
        target.drop.connect ((value, x, y) => {
            var files = compose_usable_drop_files (value);
            if (files.length == 0)
                return false;
            files_dropped (files);
            return true;
        });
        this.webview.add_controller (target);
    }

    private void add_image_size_actions () {
        this.image_size_small = new SimpleAction ("compose-image-small", null);
        this.image_size_medium = new SimpleAction ("compose-image-medium", null);
        this.image_size_original = new SimpleAction ("compose-image-original", null);
        this.image_delete = new SimpleAction ("compose-image-delete", null);
        this.unlink_action = new SimpleAction ("compose-unlink", null);
        this.link_action = new SimpleAction ("compose-link", null);
        /* Drive size/delete through in-page JS. The selected <img> is already
         * known there (contextmenu/click); relying on async current_image_id
         * made the context menu a no-op when the bridge lagged. */
        this.image_size_small.activate.connect (() => run_compose_image_js ("applySize", "small"));
        this.image_size_medium.activate.connect (() => run_compose_image_js ("applySize", "medium"));
        this.image_size_original.activate.connect (() => run_compose_image_js ("applySize", "original"));
        this.image_delete.activate.connect (() => run_compose_image_js ("requestDelete", null));
        this.unlink_action.activate.connect (remove_current_link);
        this.link_action.activate.connect (() => ComposeExtras.prompt_edit_link.begin (this, this));
        this.learn_spelling = new SimpleAction ("compose-learn-spelling", null);
        this.learn_spelling.activate.connect (() => learn_selected_spelling.begin ());
        this.paste_action = new SimpleAction ("compose-paste", null);
        this.paste_action.activate.connect (() => paste_from_clipboard.begin ());
        this.paste_match_style = new SimpleAction ("compose-paste-match-style", null);
        this.paste_match_style.activate.connect (() => paste_and_match_style ());
    }

    private void run_compose_image_js (string method, string? arg) {
        var js = arg != null
            ? "window.mailCompose && window.mailCompose.%s && window.mailCompose.%s(%s);".printf (
                method, method, js_string (arg))
            : "window.mailCompose && window.mailCompose.%s && window.mailCompose.%s();".printf (
                method, method);
        this.webview.evaluate_javascript.begin (js, -1, null, null, null, (obj, res) => {
            try {
                this.webview.evaluate_javascript.end (res);
            } catch (Error e) {
                debug ("Could not run compose image %s: %s", method, e.message);
            }
        });
    }

    private void remove_current_link () {
        this.webview.evaluate_javascript.begin (
            "window.mailCompose && window.mailCompose.removeLink && window.mailCompose.removeLink();",
            -1,
            null,
            null,
            null,
            (obj, res) => {
                try {
                    this.webview.evaluate_javascript.end (res);
                } catch (Error e) {
                    debug ("Could not remove link: %s", e.message);
                }
            }
        );
    }

    private void on_script_message (JSC.Value value) {
        string? text = null;
        if (value.is_string ())
            text = value.to_string ();
        else
            text = value.to_json (0);
        handle_compose_command (text ?? "");
    }

    private void handle_compose_command (string raw) {
        var payload = raw ?? "";
        if (payload.has_prefix ("\"") && payload.has_suffix ("\"") && payload.length >= 2)
            payload = payload.substring (1, payload.length - 2).replace ("\\\"", "\"");
        var parts = payload.split ("|");
        if (parts.length < 2)
            return;
        if (parts[0] == "select") {
            var id = parts[1].length > 0 ? parts[1] : null;
            var size = parts.length >= 3 && parts[2].length > 0 ? parts[2] : "original";
            this.current_image_id = id;
            image_selection_changed (id, size);
            return;
        }
        if (parts[0] == "imgcount") {
            inline_image_presence_changed (int.parse (parts[1]) > 0);
            return;
        }
        if (parts[0] == "size" && parts.length >= 3) {
            this.current_image_id = parts[1];
            apply_stored_image_size (parts[1], parts[2]);
            return;
        }
        if (parts[0] == "delete") {
            this.current_image_id = parts[1];
            delete_stored_image (parts[1]);
            return;
        }
        if (parts[0] == "dirty") {
            content_changed ();
            return;
        }
        if (parts[0] == "fmt") {
            var font = parts.length > 1 ? (Uri.unescape_string (parts[1]) ?? parts[1]) : "";
            var size = parts.length > 2 ? (Uri.unescape_string (parts[2]) ?? parts[2]) : "";
            var bold = parts.length > 3 ? parts[3] : "0";
            var italic = parts.length > 4 ? parts[4] : "0";
            var underline = parts.length > 5 ? parts[5] : "0";
            var strike = parts.length > 6 ? parts[6] : "0";
            format_state_changed (font, size, bold, italic, underline, strike);
            return;
        }
        if (payload.has_prefix ("pasteimg|"))
            handle_paste_image (payload);
    }

    private void handle_paste_image (string payload) {
        var rest = payload.substring ("pasteimg|".length);
        var sep = rest.index_of_char ('|');
        if (sep <= 0 || sep >= rest.length - 1)
            return;
        var mime = rest.substring (0, sep).strip ();
        var b64 = rest.substring (sep + 1)
            .replace ("\n", "")
            .replace ("\r", "")
            .replace (" ", "");
        if (mime.length == 0 || !mime.has_prefix ("image/"))
            mime = "image/png";
        var raw = Base64.decode (b64);
        if (raw.length == 0)
            return;
        try {
            insert_image (new Bytes (raw), mime, _("Pasted image"));
        } catch (Error e) {
            debug ("Could not insert pasted image: %s", e.message);
        }
    }

    public bool insert_image (Bytes bytes, string mime, string alt) throws Error {
        var pixbuf = pixbuf_from_bytes (bytes);
        var store_bytes = bytes;
        var store_mime = mime;
        var store_pixbuf = pixbuf;
        var shrunk = false;
        var keep_original = (mime == "image/jpeg" || mime == "image/png")
            && bytes.get_size () <= MAX_INLINE_IMAGE_BYTES;
        if (!keep_original) {
            var encoded = compress_under_limit (pixbuf, MAX_INLINE_IMAGE_BYTES);
            store_bytes = encoded.bytes;
            store_mime = encoded.mime;
            store_pixbuf = encoded.pixbuf;
            shrunk = true;
        }

        this.image_serial++;
        var id = "img%u".printf (this.image_serial);
        var stored = new StoredInlineImage ();
        stored.id = id;
        stored.alt = alt;
        stored.mime = store_mime;
        stored.original = store_bytes;
        stored.pixbuf = store_pixbuf;
        this.inline_images.set (id, stored);
        this.current_image_id = id;
        /* Vala owns the insert path — do not wait for the JS bridge to show the toolbar. */
        inline_image_presence_changed (true);
        image_selection_changed (id, "original");

        unowned uint8[] data = store_bytes.get_data ();
        var html = ("<img class=\"mail-inline-image\" draggable=\"true\" "
            + "data-mail-id=\"%s\" data-mail-size=\"original\" "
            + "data-mail-natural-w=\"%d\" data-mail-natural-h=\"%d\" "
            + "src=\"data:%s;base64,%s\" alt=\"%s\" width=\"%d\" height=\"%d\" "
            + "style=\"max-width:100%%;height:auto;\">").printf (
            id,
            store_pixbuf.get_width (),
            store_pixbuf.get_height (),
            store_mime,
            Base64.encode (data),
            Markup.escape_text (alt),
            store_pixbuf.get_width (),
            store_pixbuf.get_height ()
        );
        insert_image_markup (html, id);
        return shrunk;
    }

    private void apply_stored_image_size (string id, string size) {
        var stored = this.inline_images.get (id);
        if (stored == null)
            return;

        EncodedInline encoded;
        try {
            if (size == "small")
                encoded = encode_fit_width (stored, INLINE_SMALL_WIDTH);
            else if (size == "medium")
                encoded = encode_fit_width (stored, INLINE_MEDIUM_WIDTH);
            else
                encoded = encode_original (stored);
        } catch (Error e) {
            debug ("Could not encode compose image: %s", e.message);
            return;
        }

        unowned uint8[] data = encoded.bytes.get_data ();
        var src = "data:%s;base64,%s".printf (encoded.mime, Base64.encode (data));
        var js = "window.mailCompose && window.mailCompose.replaceImage(%s,%s,%d,%d,%s);".printf (
            js_string (id),
            js_string (src),
            encoded.pixbuf.get_width (),
            encoded.pixbuf.get_height (),
            js_string (size)
        );
        this.webview.evaluate_javascript.begin (js, -1, null, null, null, (obj, res) => {
            try {
                this.webview.evaluate_javascript.end (res);
            } catch (Error e) {
                debug ("Could not replace compose image: %s", e.message);
            }
        });
    }

    private void delete_stored_image (string id) {
        this.inline_images.remove (id);
        if (this.current_image_id == id)
            this.current_image_id = null;
        inline_image_presence_changed (this.inline_images.size () > 0);
        image_selection_changed (null, "original");
        var js = "window.mailCompose && window.mailCompose.removeImage(%s);".printf (js_string (id));
        this.webview.evaluate_javascript.begin (js, -1, null, null, null, (obj, res) => {
            try {
                this.webview.evaluate_javascript.end (res);
            } catch (Error e) {
                debug ("Could not delete compose image: %s", e.message);
            }
        });
    }

    private static Gdk.Pixbuf pixbuf_from_bytes (Bytes bytes) throws Error {
        var loader = new Gdk.PixbufLoader ();
        loader.write_bytes (bytes);
        loader.close ();
        unowned var pixbuf = loader.get_pixbuf ();
        if (pixbuf == null)
            throw new IOError.FAILED ("Invalid image");
        return pixbuf.copy ();
    }

    private static EncodedInline encode_jpeg (Gdk.Pixbuf pixbuf, int quality) throws Error {
        uint8[] buffer;
        pixbuf.save_to_buffer (out buffer, "jpeg", "quality", quality.to_string ());
        var encoded = new EncodedInline ();
        encoded.bytes = new Bytes (buffer);
        encoded.mime = "image/jpeg";
        encoded.pixbuf = pixbuf;
        return encoded;
    }

    private static EncodedInline encode_png (Gdk.Pixbuf pixbuf) throws Error {
        uint8[] buffer;
        pixbuf.save_to_buffer (out buffer, "png");
        var encoded = new EncodedInline ();
        encoded.bytes = new Bytes (buffer);
        encoded.mime = "image/png";
        encoded.pixbuf = pixbuf;
        return encoded;
    }

    private static EncodedInline encode_original (StoredInlineImage stored) {
        var encoded = new EncodedInline ();
        encoded.bytes = stored.original;
        encoded.mime = stored.mime;
        encoded.pixbuf = stored.pixbuf;
        return encoded;
    }

    private static EncodedInline encode_fit_width (StoredInlineImage stored, int max_width) throws Error {
        if (stored.pixbuf.get_width () <= max_width)
            return encode_original (stored);

        var height = (stored.pixbuf.get_height () * max_width + stored.pixbuf.get_width () / 2) / stored.pixbuf.get_width ();
        if (height < 1)
            height = 1;
        var scaled = stored.pixbuf.scale_simple (max_width, height, Gdk.InterpType.BILINEAR);
        if (scaled == null)
            throw new IOError.FAILED ("Could not scale image");
        if (stored.mime == "image/png" && scaled.get_has_alpha ()) {
            var png = encode_png (scaled);
            if (png.bytes.get_size () <= MAX_INLINE_IMAGE_BYTES)
                return png;
        }
        var jpeg = encode_jpeg (scaled, 80);
        if (jpeg.bytes.get_size () <= MAX_INLINE_IMAGE_BYTES)
            return jpeg;
        return compress_under_limit (scaled, MAX_INLINE_IMAGE_BYTES);
    }

    private static EncodedInline compress_under_limit (Gdk.Pixbuf pixbuf, int64 max_bytes) throws Error {
        var current = pixbuf;
        var quality = 85;
        EncodedInline? last = null;
        for (int i = 0; i < 14; i++) {
            EncodedInline encoded;
            if (i == 0 && current.get_has_alpha ()) {
                encoded = encode_png (current);
                if (encoded.bytes.get_size () <= max_bytes)
                    return encoded;
            }
            encoded = encode_jpeg (current, quality);
            last = encoded;
            if (encoded.bytes.get_size () <= max_bytes)
                return encoded;
            if (quality > 55) {
                quality -= 10;
                continue;
            }
            quality = 80;
            var width = (current.get_width () * 4) / 5;
            var height = (current.get_height () * 4) / 5;
            if (width < 48 || height < 48)
                break;
            var scaled = current.scale_simple (width, height, Gdk.InterpType.BILINEAR);
            if (scaled == null)
                break;
            current = scaled;
        }
        if (last == null)
            throw new IOError.FAILED ("Could not compress image");
        return last;
    }

    public override bool grab_focus () {
        return this.webview.grab_focus ();
    }

    public void print (Gtk.Window? parent) {
        var operation = new WebKit.PrintOperation (this.webview);
        operation.run_dialog (parent);
    }

    public delegate bool AllowChangeFunc ();

    public Gtk.DropDown create_image_size_drop (owned AllowChangeFunc? allow_change = null) {
        var drop = new Gtk.DropDown.from_strings ({
            _("Small"),
            _("Medium"),
            _("Original"),
        }) {
            selected = 2,
            valign = Gtk.Align.CENTER,
            vexpand = false,
            sensitive = false,
            visible = false,
            tooltip_text = _("Image size"),
        };
        drop.add_css_class ("compose-image-size-drop");
        drop.focus_on_click = false;
        drop.hide ();

        var syncing = false;
        inline_image_presence_changed.connect ((present) => {
            drop.visible = present;
            if (!present) {
                syncing = true;
                drop.sensitive = false;
                drop.selected = 2;
                syncing = false;
            }
        });
        image_selection_changed.connect ((id, size) => {
            if (id != null && id.length > 0)
                drop.visible = true;
            syncing = true;
            drop.sensitive = id != null && id.length > 0;
            if (size == "small")
                drop.selected = 0;
            else if (size == "medium")
                drop.selected = 1;
            else
                drop.selected = 2;
            syncing = false;
        });

        drop.notify["selected"].connect (() => {
            if (syncing || !drop.sensitive || !drop.visible)
                return;
            if (allow_change != null && !allow_change ())
                return;
            string[] sizes = { "small", "medium", "original" };
            if (drop.selected < sizes.length)
                run_compose_image_js ("applySize", sizes[drop.selected]);
        });

        return drop;
    }

    private void ensure_spell_checking () {
        if (this.spell_ready)
            return;
        this.spell_ready = true;
        enable_spell_checking ();
    }

    private void enable_spell_checking () {
        var languages = Utils.spell_language_codes ();
        this.spell_langs = new string[languages.length];
        for (uint i = 0; i < languages.length; i++)
            this.spell_langs[i] = languages[i];

        var context = this.webview.get_context ();
        context.set_spell_checking_languages (this.spell_langs);
        context.set_spell_checking_enabled (true);
        if (!Utils.hunspell_dictionaries_present_for (languages)) {
            warning (
                "No Hunspell dictionary found for compose spell checking. Install hunspell and a dictionary for your language (for example hunspell-it)."
            );
        }
    }

    private static string html_spell_lang () {
        unowned string[] names = Intl.get_language_names ();
        foreach (unowned string name in names) {
            if (name == null || name.length == 0 || name == "C" || name == "POSIX")
                continue;
            var cleaned = name.split (".")[0].split ("@")[0];
            if (cleaned.length == 0)
                continue;
            return cleaned.replace ("_", "-");
        }
        return "";
    }

    private bool on_context_menu (WebKit.ContextMenu menu, WebKit.HitTestResult hit) {
        if (!hit.context_is_editable ())
            return false;

        ensure_spell_checking ();

        var misspelled = false;
        var has_learn = false;
        var has_paste_match = false;
        var spelling_insert = 0;
        for (int i = (int) menu.get_n_items () - 1; i >= 0; i--) {
            var item = menu.get_item_at_position (i);
            var action = item.get_stock_action ();
            if (action == WebKit.ContextMenuAction.UNICODE
                || action == WebKit.ContextMenuAction.OPEN_IMAGE_IN_NEW_WINDOW
                || action == WebKit.ContextMenuAction.DOWNLOAD_IMAGE_TO_DISK
                || action == WebKit.ContextMenuAction.COPY_IMAGE_URL_TO_CLIPBOARD) {
                menu.remove (item);
                continue;
            }

            if (action == WebKit.ContextMenuAction.PASTE) {
                menu.remove (item);
                menu.insert (
                    new WebKit.ContextMenuItem.from_gaction (
                        this.paste_action, _("Paste"), null),
                    i
                );
                continue;
            }

            if (action == WebKit.ContextMenuAction.PASTE_AS_PLAIN_TEXT) {
                menu.remove (item);
                menu.insert (
                    new WebKit.ContextMenuItem.from_gaction (
                        this.paste_match_style, _("Paste and Match Style"), null),
                    i
                );
                has_paste_match = true;
                continue;
            }

            if (action == WebKit.ContextMenuAction.LEARN_SPELLING)
                has_learn = true;
            if (is_spelling_action (action))
                misspelled = true;

            var label = stock_menu_label (action);
            if (label == null)
                continue;

            menu.remove (item);
            menu.insert (new WebKit.ContextMenuItem.from_stock_action_with_label (action, label), i);
        }

        if (!has_paste_match) {
            var paste_at = -1;
            for (uint i = 0; i < menu.get_n_items (); i++) {
                var action = menu.get_item_at_position (i).get_stock_action ();
                if (action == WebKit.ContextMenuAction.PASTE
                    || action == WebKit.ContextMenuAction.PASTE_AS_PLAIN_TEXT)
                    paste_at = (int) i + 1;
            }
            var item = new WebKit.ContextMenuItem.from_gaction (
                this.paste_match_style, _("Paste and Match Style"), null);
            if (paste_at >= 0)
                menu.insert (item, paste_at);
            else
                menu.append (item);
        }

        if (misspelled) {
            select_spell_word ();
            if (!has_learn) {
                for (uint i = 0; i < menu.get_n_items (); i++) {
                    var action = menu.get_item_at_position (i).get_stock_action ();
                    if (action == WebKit.ContextMenuAction.SPELLING_GUESS
                        || action == WebKit.ContextMenuAction.NO_GUESSES_FOUND)
                        spelling_insert = (int) i + 1;
                    else if (action == WebKit.ContextMenuAction.IGNORE_SPELLING && spelling_insert == 0)
                        spelling_insert = (int) i;
                }
                menu.insert (
                    new WebKit.ContextMenuItem.from_gaction (this.learn_spelling, _("Add to Dictionary"), null),
                    spelling_insert
                );
            }
        }

        menu.append (new WebKit.ContextMenuItem.separator ());
        if (hit.context_is_link ()) {
            menu.append (new WebKit.ContextMenuItem.from_gaction (this.link_action, _("Edit Link"), null));
            menu.append (new WebKit.ContextMenuItem.from_gaction (this.unlink_action, _("Remove Link"), null));
        } else {
            menu.append (new WebKit.ContextMenuItem.from_gaction (this.link_action, _("Add Link"), null));
        }

        if (hit.context_is_image ()) {
            var sizes = new WebKit.ContextMenu ();
            sizes.append (new WebKit.ContextMenuItem.from_gaction (this.image_size_small, _("Small"), null));
            sizes.append (new WebKit.ContextMenuItem.from_gaction (this.image_size_medium, _("Medium"), null));
            sizes.append (new WebKit.ContextMenuItem.from_gaction (this.image_size_original, _("Original"), null));
            menu.prepend (new WebKit.ContextMenuItem.separator ());
            menu.prepend (new WebKit.ContextMenuItem.from_gaction (this.image_delete, _("Delete"), null));
            menu.prepend (new WebKit.ContextMenuItem.with_submenu (_("Image Size"), sizes));
        }

        return false;
    }

    private void select_spell_word () {
        this.webview.evaluate_javascript.begin (
            "window.mailCompose && window.mailCompose.selectSpellWord && window.mailCompose.selectSpellWord();",
            -1,
            null,
            null,
            null,
            (obj, res) => {
                try {
                    this.webview.evaluate_javascript.end (res);
                } catch (Error e) {
                    debug ("Could not select spelled word: %s", e.message);
                }
            }
        );
    }

    private async void learn_selected_spelling () {
        string word = "";
        try {
            var value = yield this.webview.evaluate_javascript (
                "window.mailCompose && window.mailCompose.selectSpellWord ? window.mailCompose.selectSpellWord() : ''",
                -1,
                null,
                null,
                null
            );
            if (value.is_string ())
                word = value.to_string ().strip ();
        } catch (Error e) {
            debug ("Could not read spelled word: %s", e.message);
        }
        if (word.length == 0)
            return;
        Utils.learn_enchant_word (word, this.spell_langs);
        if (this.spell_langs.length > 0)
            this.webview.get_context ().set_spell_checking_languages (this.spell_langs);
        this.webview.evaluate_javascript.begin (
            "window.mailCompose && window.mailCompose.recheckSpellWord && window.mailCompose.recheckSpellWord();",
            -1,
            null,
            null,
            null,
            (obj, res) => {
                try {
                    this.webview.evaluate_javascript.end (res);
                } catch (Error e) {
                    debug ("Could not recheck spelled word: %s", e.message);
                }
            }
        );
    }

    private static bool is_spelling_action (WebKit.ContextMenuAction action) {
        switch (action) {
            case WebKit.ContextMenuAction.SPELLING_GUESS:
            case WebKit.ContextMenuAction.NO_GUESSES_FOUND:
            case WebKit.ContextMenuAction.IGNORE_SPELLING:
            case WebKit.ContextMenuAction.LEARN_SPELLING:
            case WebKit.ContextMenuAction.IGNORE_GRAMMAR:
                return true;
            default:
                return false;
        }
    }

    private static string? stock_menu_label (WebKit.ContextMenuAction action) {
        switch (action) {
            case WebKit.ContextMenuAction.INSERT_EMOJI:
                return _("Insert Emoji");
            case WebKit.ContextMenuAction.LEARN_SPELLING:
                return _("Add to Dictionary");
            case WebKit.ContextMenuAction.IGNORE_SPELLING:
                return _("Ignore Spelling");
            default:
                return null;
        }
    }

    public void paste_and_match_style () {
        var clipboard = this.webview.get_clipboard ();
        clipboard.read_text_async.begin (null, (obj, res) => {
            try {
                var text = clipboard.read_text_async.end (res);
                if (text == null || text.length == 0)
                    return;
                insert_text (text);
            } catch (Error e) {
                debug ("Could not paste and match style: %s", e.message);
            }
        });
    }

    /* Prefer Gdk.Clipboard over WebKit DOM paste. Files become attachments
     * (Nautilus Ctrl+C would otherwise paste a path). Images use GTK first —
     * GNOME screenshot / Wayland often leave clipboardData empty (#47). */
    public async void paste_from_clipboard () {
        this.webview.grab_focus ();
        if (yield try_attach_clipboard_files ())
            return;
        if (yield try_insert_clipboard_image ())
            return;
        this.webview.execute_editing_command (WebKit.EDITING_COMMAND_PASTE);
    }

    private async bool try_attach_clipboard_files () {
        var clipboard = this.webview.get_clipboard ();
        var formats = clipboard.get_formats ();
        if (formats == null)
            return false;

        GenericArray<File>? files = null;

        if (formats.contain_gtype (typeof (Gdk.FileList))) {
            try {
                var value = yield clipboard.read_value_async (
                    typeof (Gdk.FileList),
                    Priority.DEFAULT,
                    null
                );
                if (value != null)
                    files = compose_usable_drop_files (value);
            } catch (Error e) {
                debug ("Clipboard has no FileList for paste: %s", e.message);
            }
        }

        if ((files == null || files.length == 0) && formats.contain_gtype (typeof (File))) {
            try {
                var value = yield clipboard.read_value_async (
                    typeof (File),
                    Priority.DEFAULT,
                    null
                );
                if (value != null)
                    files = compose_usable_drop_files (value);
            } catch (Error e) {
                debug ("Clipboard has no File for paste: %s", e.message);
            }
        }

        if ((files == null || files.length == 0) && formats.contain_mime_type ("text/uri-list")) {
            try {
                string mime_type;
                var stream = yield clipboard.read_async (
                    { "text/uri-list" },
                    Priority.DEFAULT,
                    null,
                    out mime_type
                );
                if (stream != null) {
                    var bytes = yield read_all_stream_bytes (stream);
                    files = compose_usable_files_from_uri_list (bytes);
                }
            } catch (Error e) {
                debug ("Clipboard has no uri-list for paste: %s", e.message);
            }
        }

        if (files == null || files.length == 0)
            return false;

        files_dropped (files);
        return true;
    }

    private async bool try_insert_clipboard_image () {
        var clipboard = this.webview.get_clipboard ();

        try {
            var texture = yield clipboard.read_texture_async (null);
            if (texture != null) {
                var png = texture.save_to_png_bytes ();
                if (png != null && png.get_size () > 0) {
                    insert_image (png, "image/png", _("Pasted image"));
                    return true;
                }
            }
        } catch (Error e) {
            debug ("Clipboard has no texture for paste: %s", e.message);
        }

        try {
            string mime_type;
            var stream = yield clipboard.read_async (
                { "image/png", "image/jpeg", "image/jpg", "image/gif", "image/bmp", "image/webp" },
                Priority.DEFAULT,
                null,
                out mime_type
            );
            if (stream != null) {
                var bytes = yield read_all_stream_bytes (stream);
                if (bytes.get_size () > 0) {
                    var mime = (mime_type != null && mime_type.has_prefix ("image/"))
                        ? mime_type
                        : "image/png";
                    insert_image (bytes, mime, _("Pasted image"));
                    return true;
                }
            }
        } catch (Error e) {
            debug ("Clipboard has no image bytes for paste: %s", e.message);
        }

        return false;
    }

    private static async Bytes read_all_stream_bytes (InputStream stream) throws Error {
        var output = new MemoryOutputStream.resizable ();
        yield output.splice_async (
            stream,
            OutputStreamSpliceFlags.CLOSE_SOURCE | OutputStreamSpliceFlags.CLOSE_TARGET,
            Priority.DEFAULT,
            null
        );
        return output.steal_as_bytes ();
    }

    public void apply_command (string command) {
        if (command == "Bold" || command == "Italic" || command == "Underline"
            || command == "Strikethrough") {
            apply_style_command.begin (command, (obj, res) => {
                try {
                    apply_style_command.end (res);
                } catch (Error e) {
                    debug ("Could not apply compose style command: %s", e.message);
                }
            });
            return;
        }
        this.webview.grab_focus ();
        this.webview.execute_editing_command (command);
    }

    /* Restore the editor selection, run execCommand, and post fmt|… before
     * returning so action state updates in the same turn as the click. */
    public async void apply_style_command (string command) throws Error {
        yield this.webview.evaluate_javascript (
            "window.mailCompose && window.mailCompose.applyStyleCommand && window.mailCompose.applyStyleCommand(%s);".printf (
                js_string (command)
            ),
            -1,
            null,
            null,
            null
        );
    }

    /* Ask the editor to re-post fmt|… so toolbar toggles follow the real
     * selection (Ctrl+B / popover clicks / caret moves). */
    public void request_format_state () {
        this.webview.evaluate_javascript.begin (
            "window.mailCompose && window.mailCompose.refreshFormat && window.mailCompose.refreshFormat();",
            -1,
            null,
            null,
            null,
            (obj, res) => {
                try {
                    this.webview.evaluate_javascript.end (res);
                } catch (Error e) {
                    debug ("Could not refresh compose format state: %s", e.message);
                }
            }
        );
    }

    /* Synchronous read of bold|italic|underline|strike for the saved editor
     * range. Returns false when there is nothing trustworthy to measure. */
    public async bool pull_format_state (
        out string bold,
        out string italic,
        out string underline,
        out string strike
    ) throws Error {
        bold = "0";
        italic = "0";
        underline = "0";
        strike = "0";
        var value = yield this.webview.evaluate_javascript (
            "window.mailCompose && window.mailCompose.queryFormatState ? window.mailCompose.queryFormatState() : 'none';",
            -1,
            null,
            null,
            null
        );
        var raw = value.is_string () ? value.to_string () : "";
        if (raw.length == 0 || raw == "none")
            return false;
        var parts = raw.split ("|");
        if (parts.length < 4)
            return false;
        bold = parts[0];
        italic = parts[1];
        underline = parts[2];
        strike = parts[3];
        return true;
    }

    public void insert_text (string text) {
        if (text.length == 0)
            return;
        this.webview.grab_focus ();
        this.webview.execute_editing_command_with_argument ("InsertText", text);
    }

    private void insert_image_markup (string html, string? id) {
        if (html.length == 0)
            return;
        this.webview.grab_focus ();
        var bind = id != null && id.length > 0
            ? "if (window.mailCompose) { window.mailCompose.bindLastImage(%s); window.mailCompose.selectLastImage(); }".printf (js_string (id))
            : "if (window.mailCompose) window.mailCompose.selectLastImage();";
        var js = """
            (function () {
                var editor = document.getElementById('editor');
                if (editor)
                    editor.focus();
                document.execCommand('insertHTML', false, %s);
                %s
            })();
        """.printf (js_string (html), bind);
        this.webview.evaluate_javascript.begin (js, -1, null, null, null, (obj, res) => {
            try {
                this.webview.evaluate_javascript.end (res);
            } catch (Error e) {
                debug ("Could not insert compose HTML: %s", e.message);
            }
        });
    }

    public void apply_color (string color) {
        apply_css_edit ("foreColor", color);
    }

    public void apply_highlight (string color) {
        apply_css_edit ("hiliteColor", color.length > 0 ? color : "transparent");
    }

    private void apply_css_edit (string command, string value) {
        this.webview.grab_focus ();
        var js = """
            (function () {
                document.execCommand('styleWithCSS', false, true);
                var cmd = %s;
                var value = %s;
                if (cmd === 'hiliteColor') {
                    if (!document.execCommand('hiliteColor', false, value))
                        document.execCommand('backColor', false, value);
                    return;
                }
                document.execCommand('foreColor', false, value ? value : 'inherit');
            })();
        """.printf (js_string (command), js_string (value));
        this.webview.evaluate_javascript.begin (js, -1, null, null, null, (obj, res) => {
            try {
                this.webview.evaluate_javascript.end (res);
            } catch (Error e) {
                debug ("Could not apply compose style: %s", e.message);
            }
        });
    }

    private void add_editing_shortcuts () {
        var shortcuts = new Gtk.ShortcutController () {
            scope = Gtk.ShortcutScope.LOCAL,
        };
        /* Ctrl+Z/Y are handled inside the contenteditable (document.execCommand),
         * so they stay on the DOM undo stack and stay fast. Do not bind them here. */
        add_edit_shortcut (shortcuts, "<Control>b", "Bold");
        add_edit_shortcut (shortcuts, "<Control>i", "Italic");
        add_edit_shortcut (shortcuts, "<Control>u", "Underline");
        add_edit_shortcut (shortcuts, "<Control><Shift>x", "Strikethrough");
        add_edit_shortcut (shortcuts, "<Control>a", WebKit.EDITING_COMMAND_SELECT_ALL);
        var paste_match = Gtk.ShortcutTrigger.parse_string ("<Control><Shift>v");
        if (paste_match != null) {
            shortcuts.add_shortcut (new Gtk.Shortcut (paste_match, new Gtk.CallbackAction ((widget, args) => {
                paste_and_match_style ();
                return true;
            })));
        }
        var link_trigger = Gtk.ShortcutTrigger.parse_string ("<Control>k");
        if (link_trigger != null) {
            shortcuts.add_shortcut (new Gtk.Shortcut (link_trigger, new Gtk.CallbackAction ((widget, args) => {
                ComposeExtras.prompt_edit_link.begin (this, this);
                return true;
            })));
        }
        string[] send_triggers = { "<Control>Return", "<Control>KP_Enter" };
        foreach (var trigger in send_triggers) {
            var parsed = Gtk.ShortcutTrigger.parse_string (trigger);
            if (parsed == null)
                continue;
            shortcuts.add_shortcut (new Gtk.Shortcut (parsed, new Gtk.CallbackAction ((widget, args) => {
                send_requested ();
                return true;
            })));
        }
        add_controller (shortcuts);

        var keys = new Gtk.EventControllerKey ();
        keys.set_propagation_phase (Gtk.PropagationPhase.CAPTURE);
        keys.key_pressed.connect (on_edit_key);
        this.webview.add_controller (keys);
    }

    private void add_edit_shortcut (Gtk.ShortcutController controller, string trigger, string command) {
        var parsed = Gtk.ShortcutTrigger.parse_string (trigger);
        if (parsed == null)
            return;

        controller.add_shortcut (new Gtk.Shortcut (parsed, new Gtk.CallbackAction ((widget, args) => {
            apply_command (command);
            return true;
        })));
    }

    private bool on_edit_key (uint keyval, uint keycode, Gdk.ModifierType state) {
        var mods = state & Gtk.accelerator_get_default_mod_mask ();
        if ((mods & Gdk.ModifierType.CONTROL_MASK) == 0)
            return false;

        var shift = (mods & Gdk.ModifierType.SHIFT_MASK) != 0;
        var key = Gdk.keyval_to_lower (keyval);
        /* Leave Ctrl+Z / Ctrl+Y to the in-page handler. */
        if (key == Gdk.Key.z || key == Gdk.Key.y)
            return false;
        if (key == Gdk.Key.b && !shift) {
            apply_command ("Bold");
            return true;
        }
        if (key == Gdk.Key.i && !shift) {
            apply_command ("Italic");
            return true;
        }
        if (key == Gdk.Key.u && !shift) {
            apply_command ("Underline");
            return true;
        }
        if (key == Gdk.Key.x && shift) {
            apply_command ("Strikethrough");
            return true;
        }
        if (key == Gdk.Key.v && shift) {
            paste_and_match_style ();
            return true;
        }
        if (key == Gdk.Key.v && !shift) {
            paste_from_clipboard.begin ();
            return true;
        }
        if (key == Gdk.Key.k && !shift) {
            ComposeExtras.prompt_edit_link.begin (this, this);
            return true;
        }
        if (!shift && (key == Gdk.Key.Return || key == Gdk.Key.KP_Enter)) {
            send_requested ();
            return true;
        }
        return false;
    }

    public async string query_link_href () {
        try {
            yield wait_loaded ();
            var value = yield this.webview.evaluate_javascript (
                "window.mailCompose && window.mailCompose.linkHref ? window.mailCompose.linkHref() : '';",
                -1,
                null,
                null,
                null
            );
            return value.is_string () ? value.to_string () : "";
        } catch (Error e) {
            debug ("Could not read link: %s", e.message);
            return "";
        }
    }

    public void apply_link (string href) {
        if (href.length == 0)
            return;
        this.webview.grab_focus ();
        var js = "window.mailCompose && window.mailCompose.applyLink && window.mailCompose.applyLink(%s);".printf (
            js_string (href)
        );
        this.webview.evaluate_javascript.begin (js, -1, null, null, null, (obj, res) => {
            try {
                this.webview.evaluate_javascript.end (res);
            } catch (Error e) {
                debug ("Could not apply link: %s", e.message);
            }
        });
    }

    public static string normalize_link_href (string raw) {
        var href = raw.strip ();
        if (href.length == 0)
            return "";
        if (Regex.match_simple ("^[a-zA-Z][a-zA-Z0-9+.-]*:", href))
            return href;
        if (href.has_prefix ("#") || href.has_prefix ("/") || href.has_prefix ("./"))
            return href;
        if (href.contains ("@") && !href.contains ("/") && !href.contains (" "))
            return "mailto:" + href;
        return "https://" + href;
    }

    public static string normalize_font_family (string font) {
        var value = (font ?? "").strip ();
        if (value.length == 0 || value.ascii_casecmp ("false") == 0)
            return "";
        var comma = value.index_of_char (',');
        if (comma > 0)
            value = value.substring (0, comma).strip ();
        if (value.has_prefix ("\"") && value.has_suffix ("\"") && value.length >= 2)
            value = value.substring (1, value.length - 2);
        else if (value.has_prefix ("'") && value.has_suffix ("'") && value.length >= 2)
            value = value.substring (1, value.length - 2);
        return value.strip ();
    }

    public static int font_family_index (GenericArray<string> families, string font) {
        var needle = normalize_font_family (font).down ();
        if (needle.length == 0)
            return -1;
        /* Editor CSS uses system-ui; map UI generics to the toolbar entries. */
        if (needle == "system-ui" || needle == "ui-sans-serif"
            || needle == "-apple-system" || needle == "blinkmacsystemfont")
            needle = "sans-serif";
        else if (needle == "ui-serif")
            needle = "serif";
        else if (needle == "ui-monospace" || needle == "ui-monospaced")
            needle = "monospace";
        for (uint i = 0; i < families.length; i++) {
            var candidate = normalize_font_family (families[i]).down ();
            if (candidate == needle)
                return (int) i;
        }
        return -1;
    }

    public static void apply_format_toggle (Gtk.ToggleButton button, string state) {
        if (state == "m") {
            if (button.active)
                button.active = false;
            if (!button.has_css_class ("compose-format-mixed"))
                button.add_css_class ("compose-format-mixed");
            return;
        }
        if (button.has_css_class ("compose-format-mixed"))
            button.remove_css_class ("compose-format-mixed");
        var want = state == "1";
        if (button.active != want)
            button.active = want;
    }

    public static int font_size_index (string size) {
        var value = (size ?? "").strip ();
        if (value.length == 0 || value.ascii_casecmp ("false") == 0)
            return -1;
        switch (value) {
            case "1":
            case "2":
                return 0;
            case "3":
                return 1;
            case "4":
            case "5":
                return 2;
            case "6":
            case "7":
                return 3;
            default:
                return -1;
        }
    }

    public void apply_font (string family) {
        this.webview.grab_focus ();
        this.webview.execute_editing_command_with_argument ("FontName", family);
    }

    public void apply_size (string size) {
        this.webview.grab_focus ();
        this.webview.execute_editing_command_with_argument ("FontSize", size);
    }

    public async string get_editor_html () throws Error {
        yield wait_loaded ();
        var value = yield this.webview.evaluate_javascript (
            """
            (function () {
                var editor = document.getElementById('editor');
                return editor ? editor.innerHTML : '';
            })();
            """,
            -1,
            null,
            null,
            null
        );
        return value.is_string () ? value.to_string () : "";
    }

    /* Replace the whole text (event notes arriving after the editor). */
    public async void set_editor_html (string html) throws Error {
        yield wait_loaded ();
        yield this.webview.evaluate_javascript (
            "(function () { var e = document.getElementById('editor'); if (e) e.innerHTML = %s; })();".printf (js_string (html)),
            -1, null, null, null);
    }

    /* Read-only text (someone else's meeting). */
    /* Extra page style for an embedded editor (e.g. fill the view). */
    public async void add_style (string css) throws Error {
        yield wait_loaded ();
        yield this.webview.evaluate_javascript (
            "(function () { var s = document.createElement('style'); s.textContent = %s; document.head.appendChild(s); })();".printf (
                Json.to_string (new Json.Node.alloc ().init_string (css), false)),
            -1, null, null, null);
    }

    public async void set_editable (bool editable) throws Error {
        yield wait_loaded ();
        yield this.webview.evaluate_javascript (
            "(function () { var e = document.getElementById('editor'); if (e) e.contentEditable = %s; })();".printf (editable ? "'true'" : "'false'"),
            -1, null, null, null);
    }

    public async void set_signature_html (string html) throws Error {
        yield wait_loaded ();
        yield this.webview.evaluate_javascript (
            """
            (function () {
                var editor = document.getElementById('editor');
                if (!editor)
                    return;
                var sig = editor.querySelector(':scope > .mail-signature');
                var html = %s;
                if (!html) {
                    if (sig)
                        sig.remove();
                    return;
                }
                if (!sig) {
                    sig = document.createElement('div');
                    sig.className = 'mail-signature';
                    var quote = editor.querySelector(':scope > .mail-quote');
                    if (quote)
                        editor.insertBefore(sig, quote);
                    else
                        editor.appendChild(sig);
                }
                sig.innerHTML = html;
            })();
            """.printf (js_string (html)),
            -1,
            null,
            null,
            null
        );
    }

    public async string get_plain () throws Error {
        string plain;
        string html;
        yield get_bodies (out plain, out html);
        return plain;
    }

    public async void get_bodies (out string plain, out string html) throws Error {
        yield wait_loaded ();
        var value = yield this.webview.evaluate_javascript (
            """
            (function () {
                var editor = document.getElementById('editor');
                if (!editor)
                    return '\x1e';
                return editor.innerText + '\x1e' + editor.innerHTML;
            })();
            """,
            -1,
            null,
            null,
            null
        );
        var raw = value.is_string () ? value.to_string () : "";
        var split = raw.index_of_char ('\x1e');
        if (split < 0) {
            plain = raw;
            html = wrap_outgoing ("");
            return;
        }

        plain = raw.substring (0, split);
        html = wrap_outgoing (raw.substring (split + 1));
    }

    private async void wait_loaded () {
        if (this.loaded)
            return;

        this.loaded_callback = wait_loaded.callback;
        if (this.loaded) {
            this.loaded_callback = null;
            return;
        }

        yield;
    }

    /* The editor is ready once its markup is parsed. Load FINISHED also
     * waits for every remote image of the quote, and a host that never
     * answers held the window blank until WebKit gave up (a minute). User
     * scripts are not injected into about:blank and the page has no message
     * bridge yet, so ask the parser state until it is past "loading". */
    private void on_load_changed (WebKit.LoadEvent load_event) {
        if (load_event == WebKit.LoadEvent.COMMITTED) {
            watch_parsed.begin ();
            return;
        }
        if (load_event == WebKit.LoadEvent.FINISHED)
            mark_loaded ();
    }

    private async void watch_parsed () {
        while (!this.loaded) {
            try {
                var state = yield this.webview.evaluate_javascript ("document.readyState", -1, null, null, null);
                if (state.is_string () && state.to_string () != "loading") {
                    mark_loaded ();
                    return;
                }
            } catch (Error e) {
                return;
            }
            Timeout.add (50, watch_parsed.callback);
            yield;
        }
    }

    /* Whichever comes first: the parsed document or the finished load. */
    private void mark_loaded () {
        if (this.loaded)
            return;
        this.loaded = true;
        this.stack.visible_child_name = "body";
        place_caret.begin ();
        ready ();
        if (this.loaded_callback != null)
            Idle.add ((owned) this.loaded_callback);
    }

    private async void place_caret () {
        var focus = this.focus_editor ? "editor.focus();" : "";
        try {
            yield this.webview.evaluate_javascript (
                editor_helpers_js (),
                -1,
                null,
                null,
                null
            );
        } catch (Error e) {
            debug ("Could not install compose helpers: %s", e.message);
        }

        try {
            yield this.webview.evaluate_javascript (
                """
                (function () {
                    var editor = document.getElementById('editor');
                    if (!editor)
                        return;
                    %s
                    var node = editor.firstElementChild || editor;
                    var range = document.createRange();
                    range.setStart(node, 0);
                    range.collapse(true);
                    var sel = window.getSelection();
                    sel.removeAllRanges();
                    sel.addRange(range);
                })();
                """.printf (focus),
                -1,
                null,
                null,
                null
            );
        } catch (Error e) {
            debug ("Could not place compose caret: %s", e.message);
        }
    }

    /* Match message-reader: GTK placeholder/stack stay white unless we flip a
     * class before the first map. WebKit alone still paints late. */
    private void sync_compose_chrome () {
        if (Adw.StyleManager.get_default ().dark)
            add_css_class ("compose-follow-dark");
        else
            remove_css_class ("compose-follow-dark");
        update_webview_background ();
    }

    private void update_webview_background () {
        var rgba = Gdk.RGBA ();
        rgba.parse (Adw.StyleManager.get_default ().dark ? "#1e1e1e" : "#ffffff");
        this.webview.set_background_color (rgba);
    }

    private bool on_decide_policy (WebKit.PolicyDecision decision, WebKit.PolicyDecisionType type) {
        if (type != WebKit.PolicyDecisionType.NAVIGATION_ACTION
            && type != WebKit.PolicyDecisionType.NEW_WINDOW_ACTION)
            return false;

        var navigation = decision as WebKit.NavigationPolicyDecision;
        if (navigation == null)
            return false;

        var action = navigation.get_navigation_action ();
        var uri = action.get_request ().get_uri ();
        if (handle_compose_uri (uri)) {
            decision.ignore ();
            return true;
        }
        if (uri != null && uri.has_prefix ("file:")) {
            decision.ignore ();
            return true;
        }

        if (action.get_navigation_type () == WebKit.NavigationType.OTHER)
            return false;

        if (action.get_navigation_type () != WebKit.NavigationType.LINK_CLICKED) {
            decision.ignore ();
            return true;
        }

        if (uri != null && uri.length > 0) {
            try {
                AppInfo.launch_default_for_uri (uri, null);
            } catch (Error e) {
                warning ("Could not open link: %s", e.message);
            }
        }

        decision.ignore ();
        return true;
    }

    private bool handle_compose_uri (string? uri) {
        if (uri == null || !uri.has_prefix ("mail-compose:"))
            return false;
        var payload = uri.substring ("mail-compose:".length);
        if (payload.has_prefix ("//do/"))
            payload = payload.substring (5);
        else if (payload.has_prefix ("//"))
            payload = payload.substring (2);
        var decoded = Uri.unescape_string (payload);
        handle_compose_command (decoded ?? payload);
        return true;
    }

    private static string build_document (
        MessageContent? quoted,
        bool forward_quote,
        bool resend,
        string signature_html,
        string? initial_html,
        string content_policy_meta
    ) {
        var editor = new StringBuilder ();
        if (initial_html != null) {
            editor.append (initial_html.length > 0 ? initial_html : "<p><br></p>");
        } else if (quoted != null && resend) {
            var fragment = Utils.compose_edit_fragment (quoted);
            editor.append (fragment.length > 0 ? fragment : "<p><br></p>");
        } else {
            editor.append ("<p><br></p>");
            if (signature_html.length > 0) {
                editor.append ("<div class=\"mail-signature\">");
                editor.append (signature_html);
                editor.append ("</div>");
            }
            if (quoted != null) {
                editor.append ("<p><br></p>");
                editor.append ("<blockquote class=\"mail-quote");
                if (forward_quote)
                    editor.append (" forward");
                editor.append ("\">");
                var attribution = Utils.quote_attribution_html (quoted);
                if (attribution.length > 0) {
                    editor.append ("<div class=\"mail-attribution\">");
                    editor.append (attribution);
                    editor.append ("</div>");
                }
                var fragment = Utils.quote_html_fragment (quoted);
                if (fragment.length > 0) {
                    editor.append ("<div class=\"mail-quote-body\">");
                    editor.append (fragment);
                    editor.append ("</div>");
                }
                editor.append ("</blockquote>");
            }
        }

        var html = new StringBuilder ();
        html.append ("<!DOCTYPE html><html><head><meta charset=\"utf-8\">");
        html.append (content_policy_meta);
        html.append (compose_style (false));
        html.append ("</head><body><div id=\"editor\" contenteditable=\"true\" spellcheck=\"true\"");
        var lang = html_spell_lang ();
        if (lang.length > 0)
            html.append_printf (" lang=\"%s\"", lang);
        html.append (">");
        html.append (editor.str);
        html.append ("</div></body></html>");
        return html.str;
    }

    private static string wrap_outgoing (string inner) {
        var html = new StringBuilder ();
        html.append ("<!DOCTYPE html><html><head><meta charset=\"utf-8\">");
        html.append (compose_style (true));
        html.append ("</head><body>");
        html.append ("<div class=\"mail-compose\" style=\"padding:12px 20px 16px 20px;\">");
        html.append (inner);
        html.append ("</div></body></html>");
        return html.str;
    }

    private static string compose_style (bool outgoing) {
        var dark = Adw.StyleManager.get_default ().dark;
        var bg = dark ? "#1e1e1e" : "#ffffff";
        var fg = dark ? "#eeeeee" : "#1a1a1a";
        var scheme = dark ? "dark" : "only light";
        var css = new StringBuilder ("<style>");
        if (!outgoing) {
            css.append_printf ("""
html { color-scheme: %s; background: %s; }
body {
  margin: 0;
  padding: 12px 16px 16px 20px;
  background: %s;
  color: %s;
  font: 15px/1.4 system-ui, sans-serif;
}
""", scheme, bg, bg, fg);
            css.append ("""
#editor { outline: none; min-height: 12em; }
#editor > p { margin: 0; }
#editor ul, #editor ol {
  margin: 0.2em 0;
  padding-inline-start: 1.6em;
}
#editor li { margin: 0.12em 0; }
#editor ul ul, #editor ol ol, #editor ul ol, #editor ol ul { margin: 0; }
#editor blockquote:not(.mail-quote) {
  margin: 0 0 0 1.5em;
  padding: 0;
  border: none;
}
#editor img.mail-inline-image {
  height: auto;
  max-width: 100%;
  cursor: grab;
  outline: none;
}
#editor img.mail-inline-image.mail-img-selected {
  outline: 2px solid #3584e4;
  outline-offset: 2px;
}
""");
        } else {
            css.append ("""
body {
  margin: 0;
  padding: 0;
  font: 14px/1.4 sans-serif;
  color: #1a1a1a;
}
.mail-compose { padding: 12px 20px 16px 20px; }
body > p, .mail-compose > p { margin: 0; }
body ul, body ol, .mail-compose ul, .mail-compose ol {
  margin: 0.2em 0;
  padding-inline-start: 1.6em;
}
body li, .mail-compose li { margin: 0.12em 0; }
body ul ul, body ol ol, body ul ol, body ol ul,
.mail-compose ul ul, .mail-compose ol ol, .mail-compose ul ol, .mail-compose ol ul { margin: 0; }
blockquote:not(.mail-quote) {
  margin: 0 0 0 1.5em;
  padding: 0;
  border: none;
}
.mail-compose img {
  max-width: 100%;
  height: auto;
}
""");
        }

        css.append ("""
.mail-quote {
  margin: 0.75em 0 0 0;
  padding: 0 0 0 12px;
  border-left: 2px solid """);
        css.append (outgoing ? "#b0b0b0" : "color-mix(in srgb, CanvasText 38%, transparent)");
        css.append (""";
  color: inherit;
}
.mail-quote.forward {
  border-left-width: 3px;
  border-left-color: #3584e4;
}
""");
        if (!outgoing) {
            css.append ("""
@media (prefers-color-scheme: dark) {
  .mail-quote.forward { border-left-color: #78baff; }
}
""");
        }
        css.append ("""
.mail-quote p,
.mail-quote li,
.mail-quote h1,
.mail-quote h2,
.mail-quote h3,
.mail-quote h4,
.mail-quote h5,
.mail-quote h6 {
  margin: 0;
}
.mail-quote .mail-attribution {
  margin: 0 0 1.15em 0;
  font-style: italic;
  color: """);
        css.append (outgoing ? "#5c5c5c" : "color-mix(in srgb, CanvasText 52%, transparent)");
        css.append (""";
}
.mail-quote img {
  max-width: 100%;
  height: auto;
}
.mail-signature {
  margin: 1.7em 0 1em 0;
}
.mail-signature p {
  margin: 0;
}
.mail-signature-mark {
  margin: 0 0 0.35em 0;
}
.mail-signature img {
  max-width: 100%;
  height: auto;
}
""");
        css.append ("</style>");
        return css.str;
    }

    private static string editor_helpers_js () {
        return """
            (function () {
                var editor = document.getElementById('editor');
                if (!editor || editor.dataset.mailKeys === '1')
                    return;
                editor.dataset.mailKeys = '1';
                var applying = false;
                var selectedImg = null;
                var contextLink = null;
                var SIZE_SMALL = """ + INLINE_SMALL_WIDTH.to_string () + """;
                var SIZE_MEDIUM = """ + INLINE_MEDIUM_WIDTH.to_string () + """;

                function closest(node, selector) {
                    if (!node)
                        return null;
                    if (node.nodeType === 3)
                        node = node.parentElement;
                    return node && node.closest ? node.closest(selector) : null;
                }

                function listItem() {
                    var sel = window.getSelection();
                    if (!sel || !sel.rangeCount)
                        return null;
                    return closest(sel.anchorNode, 'li');
                }

                function inLockedRegion() {
                    var sel = window.getSelection();
                    if (!sel || !sel.rangeCount)
                        return false;
                    return !!closest(sel.anchorNode, '.mail-quote, .mail-signature');
                }

                function resizableImage(node) {
                    return node && node.tagName === 'IMG' && editor.contains(node)
                        && !closest(node, '.mail-quote, .mail-signature');
                }

                function postCompose(message) {
                    try {
                        if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.compose) {
                            window.webkit.messageHandlers.compose.postMessage(message);
                            return;
                        }
                    } catch (err) {
                    }
                    var iframe = document.getElementById('mail-compose-bridge');
                    if (!iframe) {
                        iframe = document.createElement('iframe');
                        iframe.id = 'mail-compose-bridge';
                        iframe.setAttribute('hidden', 'true');
                        iframe.setAttribute('aria-hidden', 'true');
                        iframe.style.display = 'none';
                        iframe.style.width = '0';
                        iframe.style.height = '0';
                        iframe.style.border = '0';
                        iframe.style.position = 'absolute';
                        document.documentElement.appendChild(iframe);
                    }
                    iframe.src = 'mail-compose://do/' + encodeURIComponent(message);
                }

                function imageId(img) {
                    return img && img.getAttribute('data-mail-id');
                }

                function rememberNatural(img) {
                    if (!img)
                        return;
                    var nw = parseInt(img.getAttribute('data-mail-natural-w'), 10);
                    var nh = parseInt(img.getAttribute('data-mail-natural-h'), 10);
                    if (!(nw > 0) && img.naturalWidth > 0)
                        nw = img.naturalWidth;
                    if (!(nh > 0) && img.naturalHeight > 0)
                        nh = img.naturalHeight;
                    if (!(nw > 0))
                        nw = parseInt(img.getAttribute('width'), 10) || 0;
                    if (!(nh > 0))
                        nh = parseInt(img.getAttribute('height'), 10) || 0;
                    if (nw > 0)
                        img.setAttribute('data-mail-natural-w', String(nw));
                    if (nh > 0)
                        img.setAttribute('data-mail-natural-h', String(nh));
                    return { w: nw || 0, h: nh || 0 };
                }

                /* Instant, in-page resize. Vala may later replace the data URI
                 * with a recompressed copy; the UI must not depend on that.
                 * Size UI lives in the GTK format toolbar, not a floating bar. */
                function applySize(size) {
                    var img = selectedImg;
                    if (!img || !resizableImage(img))
                        return;
                    var nat = rememberNatural(img);
                    var target = size === 'small' ? SIZE_SMALL
                        : size === 'medium' ? SIZE_MEDIUM
                        : nat.w;
                    if (size !== 'original' && nat.w > 0 && nat.w < target)
                        target = nat.w;
                    if (!(target > 0))
                        return;
                    var height = nat.w > 0
                        ? Math.max(1, Math.round(nat.h * target / nat.w))
                        : 0;
                    img.setAttribute('width', String(target));
                    if (height > 0)
                        img.setAttribute('height', String(height));
                    img.style.width = target + 'px';
                    img.style.height = 'auto';
                    img.style.maxWidth = '100%';
                    img.setAttribute('data-mail-size', size);
                    notifySelection();
                    var id = imageId(img);
                    if (id)
                        postCompose('size|' + id + '|' + size);
                }

                function notifyImagePresence() {
                    var images = editor.querySelectorAll('img');
                    var n = 0;
                    for (var i = 0; i < images.length; i++) {
                        if (resizableImage(images[i]))
                            n++;
                    }
                    postCompose('imgcount|' + n);
                }

                function normalizeFontName(name) {
                    if (!name || name === 'false')
                        return '';
                    name = String(name).trim();
                    var first = name.split(',')[0].trim();
                    return first.replace(/^["']+|["']+$/g, '');
                }

                function mapToolbarFontName(name) {
                    var n = normalizeFontName(name);
                    var low = n.toLowerCase();
                    if (!low)
                        return '';
                    if (low === 'system-ui' || low === 'ui-sans-serif'
                        || low === '-apple-system' || low === 'blinkmacsystemfont')
                        return 'sans-serif';
                    if (low === 'ui-serif')
                        return 'serif';
                    if (low === 'ui-monospace' || low === 'ui-monospaced')
                        return 'monospace';
                    return n;
                }

                function explicitFontFamily(el) {
                    while (el && editor.contains(el)) {
                        if (el.tagName === 'FONT') {
                            var face = el.getAttribute('face');
                            if (face)
                                return mapToolbarFontName(face);
                        }
                        if (el.style && el.style.fontFamily)
                            return mapToolbarFontName(el.style.fontFamily);
                        var attr = el.getAttribute && el.getAttribute('style');
                        if (attr) {
                            var m = /font-family\s*:\s*([^;]+)/i.exec(attr);
                            if (m)
                                return mapToolbarFontName(m[1]);
                        }
                        el = el.parentElement;
                    }
                    return '';
                }

                function mapPxToFontSize(px) {
                    if (!(px > 0))
                        return '';
                    if (px < 13)
                        return '2';
                    if (px < 17)
                        return '3';
                    if (px < 23)
                        return '4';
                    return '6';
                }

                function fontSizeForElement(startEl) {
                    var el = startEl;
                    while (el && editor.contains(el)) {
                        if (el.tagName === 'FONT') {
                            var sz = el.getAttribute('size');
                            if (sz && /^[1-7]$/.test(sz))
                                return sz;
                        }
                        if (el.style && el.style.fontSize) {
                            var px = parseFloat(el.style.fontSize);
                            var mapped = mapPxToFontSize(px);
                            if (mapped)
                                return mapped;
                        }
                        el = el.parentElement;
                    }
                    if (!startEl || !editor.contains(startEl))
                        return '';
                    try {
                        return mapPxToFontSize(parseFloat(window.getComputedStyle(startEl).fontSize));
                    } catch (err) {
                        return '';
                    }
                }

                function fontForElement(el) {
                    if (!el || !editor.contains(el))
                        return '';
                    var explicit = explicitFontFamily(el);
                    if (explicit)
                        return explicit;
                    try {
                        return mapToolbarFontName(window.getComputedStyle(el).fontFamily || '');
                    } catch (err) {
                        return '';
                    }
                }

                function fontForTextNode(textNode) {
                    if (!textNode || textNode.nodeType !== 3)
                        return '';
                    return fontForElement(textNode.parentElement);
                }

                function elementForCaret() {
                    var sel = window.getSelection();
                    if (!sel || !sel.rangeCount)
                        return null;
                    var n = sel.getRangeAt(0).startContainer;
                    if (!n)
                        return null;
                    if (n.nodeType === 3)
                        return n.parentElement;
                    if (n.nodeType === 1)
                        return n;
                    return null;
                }

                function formatFlag(el, tagNames, cssProp, cssTest) {
                    while (el && editor.contains(el)) {
                        if (tagNames.indexOf(el.tagName) >= 0)
                            return true;
                        try {
                            var cs = window.getComputedStyle(el);
                            if (cssProp === 'fontWeight') {
                                var fw = cs.fontWeight;
                                if (fw === 'bold' || fw === 'bolder')
                                    return true;
                                var n = parseInt(fw, 10);
                                if (n >= 600)
                                    return true;
                            } else if (cssTest(cs))
                                return true;
                        } catch (err) {
                        }
                        el = el.parentElement;
                    }
                    return false;
                }

                function isBoldEl(el) {
                    return formatFlag(el, ['B', 'STRONG'], 'fontWeight', function () { return false; });
                }

                function isItalicEl(el) {
                    return formatFlag(el, ['I', 'EM'], 'fontStyle', function (cs) {
                        return cs.fontStyle === 'italic' || cs.fontStyle === 'oblique';
                    });
                }

                function isUnderlineEl(el) {
                    return formatFlag(el, ['U'], 'textDecoration', function (cs) {
                        var d = cs.textDecorationLine || cs.textDecoration || '';
                        return d.indexOf('underline') >= 0;
                    });
                }

                function isStrikeEl(el) {
                    return formatFlag(el, ['S', 'STRIKE', 'DEL'], 'textDecoration', function (cs) {
                        var d = cs.textDecorationLine || cs.textDecoration || '';
                        return d.indexOf('line-through') >= 0;
                    });
                }

                function textNodesInSelection() {
                    var sel = window.getSelection();
                    if (!sel || !sel.rangeCount)
                        return [];
                    var range = sel.getRangeAt(0);
                    if (range.collapsed) {
                        var n = range.startContainer;
                        if (n && n.nodeType === 3 && editor.contains(n))
                            return [n];
                        /* Caret often sits on an Element (empty line, <br>,
                         * block edge). Do not pretend there is no style. */
                        return [];
                    }
                    var root = range.commonAncestorContainer;
                    if (root.nodeType === 3)
                        root = root.parentNode;
                    if (!root)
                        return [];
                    var walker = document.createTreeWalker(root, NodeFilter.SHOW_TEXT, null);
                    var nodes = [];
                    var node;
                    while (node = walker.nextNode()) {
                        if (!editor.contains(node))
                            continue;
                        try {
                            if (range.intersectsNode(node))
                                nodes.push(node);
                        } catch (err) {
                        }
                    }
                    return nodes;
                }

                function triState(set) {
                    if (set.size === 0)
                        return '0';
                    if (set.size === 1)
                        return set.has(true) ? '1' : '0';
                    return 'm';
                }

                function singleFromSet(set) {
                    if (set.size !== 1)
                        return '';
                    return set.values().next().value;
                }

                var savedRange = null;
                function saveSelection() {
                    var sel = window.getSelection();
                    if (!sel || !sel.rangeCount)
                        return;
                    var node = sel.anchorNode;
                    if (!node || !editor.contains(node))
                        return;
                    try {
                        savedRange = sel.getRangeAt(0).cloneRange();
                    } catch (err) {
                    }
                }

                function restoreSelection() {
                    if (!savedRange)
                        return false;
                    try {
                        var sel = window.getSelection();
                        sel.removeAllRanges();
                        sel.addRange(savedRange.cloneRange());
                        return true;
                    } catch (err) {
                        return false;
                    }
                }

                function elementForRange(range) {
                    if (!range)
                        return null;
                    var n = range.startContainer;
                    if (!n)
                        return null;
                    if (n.nodeType === 3)
                        return n.parentElement;
                    if (n.nodeType === 1)
                        return n;
                    return null;
                }

                function formatRange() {
                    var sel = window.getSelection();
                    if (sel && sel.rangeCount) {
                        var live = sel.getRangeAt(0);
                        if (live && (editor.contains(live.startContainer)
                            || (live.commonAncestorContainer
                                && editor.contains(live.commonAncestorContainer))))
                            return live;
                    }
                    return savedRange;
                }

                function measureFormatFlags() {
                    /* Prefer the live selection; if the style popover stole
                     * focus, fall back to savedRange. Returns null when there
                     * is nothing trustworthy to measure. */
                    var sel = window.getSelection();
                    if ((!sel || !sel.rangeCount || !editor.contains(sel.anchorNode)) && savedRange)
                        restoreSelection();
                    var textNodes = textNodesInSelection();
                    var el = null;
                    if (textNodes.length === 0) {
                        el = elementForCaret();
                        if (!(el && editor.contains(el))) {
                            var fallback = formatRange();
                            if (fallback) {
                                el = elementForRange(fallback);
                                if (el && editor.contains(el) && fallback.collapsed
                                    && fallback.startContainer
                                    && fallback.startContainer.nodeType === 3
                                    && editor.contains(fallback.startContainer))
                                    textNodes = [fallback.startContainer];
                            }
                        }
                    }
                    if (textNodes.length === 0 && !(el && editor.contains(el)))
                        return null;

                    var fonts = new Set();
                    var sizes = new Set();
                    var boldSet = new Set();
                    var italicSet = new Set();
                    var underlineSet = new Set();
                    var strikeSet = new Set();
                    if (textNodes.length === 0) {
                        var famEl = fontForElement(el);
                        if (famEl)
                            fonts.add(famEl);
                        var szEl = fontSizeForElement(el);
                        if (szEl)
                            sizes.add(szEl);
                        boldSet.add(isBoldEl(el));
                        italicSet.add(isItalicEl(el));
                        underlineSet.add(isUnderlineEl(el));
                        strikeSet.add(isStrikeEl(el));
                    } else {
                        for (var i = 0; i < textNodes.length; i++) {
                            var tn = textNodes[i];
                            var fam = fontForTextNode(tn);
                            if (fam)
                                fonts.add(fam);
                            var elTn = tn.parentElement;
                            if (elTn) {
                                var sz = fontSizeForElement(elTn);
                                if (sz)
                                    sizes.add(sz);
                                boldSet.add(isBoldEl(elTn));
                                italicSet.add(isItalicEl(elTn));
                                underlineSet.add(isUnderlineEl(elTn));
                                strikeSet.add(isStrikeEl(elTn));
                            }
                        }
                    }
                    var fontOut = '';
                    if (fonts.size === 1)
                        fontOut = singleFromSet(fonts);
                    else if (fonts.size > 1)
                        fontOut = '';
                    var sizeOut = '';
                    if (sizes.size === 1)
                        sizeOut = singleFromSet(sizes);
                    else if (sizes.size > 1)
                        sizeOut = '';
                    return {
                        font: fontOut,
                        size: sizeOut,
                        bold: triState(boldSet),
                        italic: triState(italicSet),
                        underline: triState(underlineSet),
                        strike: triState(strikeSet)
                    };
                }

                var lastFmt = null;
                function notifyFormatState() {
                    if (selectedImg) {
                        var imgFmt = 'fmt|||0|0|0|0';
                        if (lastFmt !== imgFmt) {
                            lastFmt = imgFmt;
                            postCompose(imgFmt);
                        }
                        return;
                    }
                    var measured = measureFormatFlags();
                    if (!measured)
                        return;
                    var msg = 'fmt|' + encodeURIComponent(measured.font) + '|' + encodeURIComponent(measured.size)
                        + '|' + measured.bold + '|' + measured.italic
                        + '|' + measured.underline + '|' + measured.strike;
                    if (msg === lastFmt)
                        return;
                    lastFmt = msg;
                    postCompose(msg);
                }

                var formatTimer = 0;
                function scheduleFormatNotify() {
                    if (formatTimer)
                        clearTimeout(formatTimer);
                    formatTimer = setTimeout(function () {
                        formatTimer = 0;
                        notifyFormatState();
                    }, 40);
                }

                function notifySelection() {
                    var id = imageId(selectedImg) || '';
                    var size = (selectedImg && selectedImg.getAttribute('data-mail-size')) || 'original';
                    postCompose('select|' + id + '|' + size);
                }

                function clearSelection() {
                    if (selectedImg)
                        selectedImg.classList.remove('mail-img-selected');
                    selectedImg = null;
                    notifySelection();
                }

                function selectImage(img) {
                    rememberNatural(img);
                    if (selectedImg !== img) {
                        if (selectedImg)
                            selectedImg.classList.remove('mail-img-selected');
                        selectedImg = img;
                        img.classList.add('mail-inline-image', 'mail-img-selected');
                    }
                    notifySelection();
                }

                window.mailCompose = {
                    refreshFormat: function () {
                        lastFmt = null;
                        restoreSelection();
                        notifyFormatState();
                        scheduleFormatNotify();
                    },
                    queryFormatState: function () {
                        var measured = measureFormatFlags();
                        if (!measured)
                            return 'none';
                        return measured.bold + '|' + measured.italic + '|'
                            + measured.underline + '|' + measured.strike;
                    },
                    applyStyleCommand: function (command) {
                        var map = {
                            Bold: 'bold',
                            Italic: 'italic',
                            Underline: 'underline',
                            Strikethrough: 'strikeThrough'
                        };
                        var cmd = map[command] || command;
                        editor.focus();
                        restoreSelection();
                        document.execCommand(cmd, false, null);
                        saveSelection();
                        lastFmt = null;
                        notifyFormatState();
                    },
                    bindLastImage: function (id) {
                        var img = id
                            ? editor.querySelector('img[data-mail-id="' + id + '"]')
                            : null;
                        if (!img) {
                            var images = editor.querySelectorAll('img');
                            for (var i = images.length - 1; i >= 0; i--) {
                                if (resizableImage(images[i])) {
                                    img = images[i];
                                    break;
                                }
                            }
                        }
                        if (!img || !resizableImage(img))
                            return;
                        img.classList.add('mail-inline-image');
                        img.setAttribute('draggable', 'true');
                        img.setAttribute('data-mail-id', id);
                        if (!img.getAttribute('data-mail-size'))
                            img.setAttribute('data-mail-size', 'original');
                        rememberNatural(img);
                        if (!img.complete || !(img.naturalWidth > 0)) {
                            img.addEventListener('load', function () {
                                rememberNatural(img);
                            }, { once: true });
                        }
                        notifyImagePresence();
                    },
                    applySize: applySize,
                    requestSize: applySize,
                    requestDelete: function () {
                        var img = selectedImg;
                        var id = imageId(img);
                        if (img)
                            img.remove();
                        clearSelection();
                        notifyImagePresence();
                        if (id)
                            postCompose('delete|' + id);
                    },
                    replaceImage: function (id, src, width, height, size) {
                        var img = editor.querySelector('img[data-mail-id="' + id + '"]');
                        if (!img)
                            return;
                        rememberNatural(img);
                        img.src = src;
                        img.setAttribute('width', width);
                        img.setAttribute('height', height);
                        img.style.width = width + 'px';
                        img.style.maxWidth = '100%';
                        img.style.height = 'auto';
                        img.setAttribute('data-mail-size', size);
                        if (selectedImg === img || imageId(selectedImg) === id)
                            selectImage(img);
                    },
                    removeImage: function (id) {
                        var img = editor.querySelector('img[data-mail-id="' + id + '"]');
                        if (img)
                            img.remove();
                        clearSelection();
                        notifyImagePresence();
                    },
                    linkHref: function () {
                        var sel = window.getSelection();
                        var link = null;
                        if (sel && sel.rangeCount)
                            link = closest(sel.anchorNode, 'a');
                        if (!link)
                            link = contextLink;
                        if (!link || !editor.contains(link))
                            return '';
                        if (closest(link, '.mail-quote, .mail-signature'))
                            return '';
                        return link.getAttribute('href') || '';
                    },
                    applyLink: function (href) {
                        if (!href || inLockedRegion())
                            return;
                        var sel = window.getSelection();
                        var link = null;
                        if (sel && sel.rangeCount)
                            link = closest(sel.anchorNode, 'a');
                        if (!link)
                            link = contextLink;
                        if (link && editor.contains(link)
                            && !closest(link, '.mail-quote, .mail-signature')) {
                            link.setAttribute('href', href);
                            contextLink = link;
                            return;
                        }
                        if (!sel || !sel.rangeCount)
                            return;
                        if (sel.isCollapsed)
                            window.mailCompose.selectSpellWord();
                        sel = window.getSelection();
                        if (!sel || !sel.rangeCount)
                            return;
                        if (!sel.isCollapsed) {
                            document.execCommand('createLink', false, href);
                            return;
                        }
                        var a = document.createElement('a');
                        a.setAttribute('href', href);
                        a.textContent = href;
                        var range = sel.getRangeAt(0);
                        range.insertNode(a);
                        placeCaretAfter(a);
                        contextLink = a;
                    },
                    removeLink: function () {
                        var link = contextLink;
                        contextLink = null;
                        if (!link || !editor.contains(link))
                            return;
                        if (closest(link, '.mail-quote, .mail-signature'))
                            return;
                        var parent = link.parentNode;
                        while (link.firstChild)
                            parent.insertBefore(link.firstChild, link);
                        parent.removeChild(link);
                        parent.normalize();
                    },
                    spellWord: function () {
                        var sel = window.getSelection();
                        if (!sel || !sel.rangeCount)
                            return '';
                        var text = sel.toString().replace(/^\s+|\s+$/g, '');
                        if (text && !/\s/.test(text))
                            return text;
                        var range = sel.getRangeAt(0);
                        var node = range.startContainer;
                        if (node.nodeType !== 3)
                            return '';
                        var data = node.data;
                        var offset = range.startOffset;
                        var isWord = function (ch) {
                            return /[A-Za-zÀ-ÿ0-9'’\-]/.test(ch);
                        };
                        var start = offset;
                        var end = offset;
                        while (start > 0 && isWord(data.charAt(start - 1)))
                            start--;
                        while (end < data.length && isWord(data.charAt(end)))
                            end++;
                        return data.slice(start, end);
                    },
                    selectSpellWord: function () {
                        var sel = window.getSelection();
                        if (!sel || !sel.rangeCount)
                            return '';
                        if (!sel.isCollapsed) {
                            var selected = sel.toString().replace(/^\s+|\s+$/g, '');
                            return selected && !/\s/.test(selected) ? selected : '';
                        }
                        var range = sel.getRangeAt(0);
                        var node = range.startContainer;
                        if (node.nodeType !== 3)
                            return '';
                        var data = node.data;
                        var offset = range.startOffset;
                        var isWord = function (ch) {
                            return /[A-Za-zÀ-ÿ0-9'’\-]/.test(ch);
                        };
                        var start = offset;
                        var end = offset;
                        while (start > 0 && isWord(data.charAt(start - 1)))
                            start--;
                        while (end < data.length && isWord(data.charAt(end)))
                            end++;
                        if (start >= end)
                            return '';
                        range = document.createRange();
                        range.setStart(node, start);
                        range.setEnd(node, end);
                        sel.removeAllRanges();
                        sel.addRange(range);
                        return data.slice(start, end);
                    },
                    recheckSpellWord: function () {
                        var word = this.selectSpellWord();
                        if (!word)
                            return;
                        document.execCommand('insertText', false, word);
                    },
                    selectLastImage: function () {
                        var images = editor.querySelectorAll('img');
                        for (var i = images.length - 1; i >= 0; i--) {
                            if (resizableImage(images[i])) {
                                selectImage(images[i]);
                                return;
                            }
                        }
                    }
                };

                function hrefForToken(token) {
                    if (/^[A-Z0-9._%+\-]+@[A-Z0-9.\-]+\.[A-Z]{2,}$/i.test(token))
                        return 'mailto:' + token;
                    if (/^https?:\/\/[^\s<>]+$/i.test(token))
                        return token;
                    if (/^www\.[^\s<>]+\.[A-Z]{2,}/i.test(token))
                        return 'https://' + token;
                    if (/^(?:[A-Z0-9](?:[A-Z0-9\-]*[A-Z0-9])?\.)+(?:com|org|net|edu|gov|io|it|eu|app|dev|info|biz|co|uk|us|de|fr|es|nl|be|ch|at|pl|me|tv|xyz|cloud|mail|online)(?:\/[^\s<>]*)?$/i.test(token)
                        && token.indexOf('@') < 0)
                        return 'https://' + token;
                    return null;
                }

                function placeCaretAfter(node) {
                    var sel = window.getSelection();
                    var range = document.createRange();
                    range.setStartAfter(node);
                    range.collapse(true);
                    sel.removeAllRanges();
                    sel.addRange(range);
                }

                function tryAutoLink(forceEnd) {
                    if (applying || inLockedRegion())
                        return;
                    var sel = window.getSelection();
                    if (!sel || !sel.rangeCount || !sel.isCollapsed)
                        return;
                    var node = sel.anchorNode;
                    if (!node || node.nodeType !== 3)
                        return;
                    if (closest(node, 'a'))
                        return;
                    var data = node.data;
                    var offset = sel.anchorOffset;
                    if (offset < 1)
                        return;
                    var delim = /[\s.,;:!?)]/;
                    var tokenEnd = offset;
                    if (!forceEnd) {
                        if (!delim.test(data.charAt(tokenEnd - 1)))
                            return;
                        tokenEnd--;
                    }
                    while (tokenEnd > 0 && delim.test(data.charAt(tokenEnd - 1)))
                        tokenEnd--;
                    var start = tokenEnd;
                    while (start > 0 && !/[\s<>"'()\[\]{}]/.test(data.charAt(start - 1)))
                        start--;
                    var token = data.slice(start, tokenEnd).replace(/[.,;:!?]+$/g, '');
                    if (!token)
                        return;
                    var href = hrefForToken(token);
                    if (!href)
                        return;
                    applying = true;
                    var range = document.createRange();
                    range.setStart(node, start);
                    range.setEnd(node, start + token.length);
                    sel.removeAllRanges();
                    sel.addRange(range);
                    document.execCommand('createLink', false, href);
                    var link = closest(window.getSelection().anchorNode, 'a');
                    if (link)
                        placeCaretAfter(link);
                    else
                        window.getSelection().collapseToEnd();
                    applying = false;
                }

                function tryAutoList() {
                    if (applying || inLockedRegion() || listItem())
                        return;
                    var sel = window.getSelection();
                    if (!sel || !sel.rangeCount || !sel.isCollapsed)
                        return;
                    var node = sel.anchorNode;
                    if (!node || node.nodeType !== 3)
                        return;
                    var offset = sel.anchorOffset;
                    var prefix = node.data.slice(0, offset);
                    var unordered = prefix.match(/^(?:[-*•]) $/);
                    var ordered = prefix.match(/^\d{1,3}[.)] $/);
                    var match = unordered || ordered;
                    if (!match)
                        return;
                    var block = closest(node, 'p, div, h1, h2, h3, h4, h5, h6') || node.parentElement;
                    if (!block || block.id === 'editor')
                        return;
                    var before = node.data.slice(0, offset - match[0].length);
                    if (before.replace(/\u00a0/g, ' ').trim().length > 0)
                        return;
                    applying = true;
                    node.data = before + node.data.slice(offset);
                    var range = document.createRange();
                    range.setStart(node, before.length);
                    range.collapse(true);
                    sel.removeAllRanges();
                    sel.addRange(range);
                    document.execCommand(ordered ? 'insertOrderedList' : 'insertUnorderedList');
                    applying = false;
                }

                editor.addEventListener('click', function (e) {
                    if (resizableImage(e.target)) {
                        e.stopPropagation();
                        selectImage(e.target);
                    }
                });

                /* Secondary path: Vala Ctrl+V / Paste reads Gdk.Clipboard first
                 * (#47). Keep harvesting DOM paste leftovers (image/* items or
                 * blob:/data: <img>) so send still gets CID MIME parts. */
                function pasteDataUrl(dataUrl, fallbackMime) {
                    var comma = dataUrl.indexOf(',');
                    if (comma < 0)
                        return;
                    var header = dataUrl.slice(0, comma);
                    var b64 = dataUrl.slice(comma + 1);
                    var mime = fallbackMime || 'image/png';
                    var match = /data:(image\/[a-zA-Z0-9.+-]+)/.exec(header);
                    if (match)
                        mime = match[1];
                    postCompose('pasteimg|' + mime + '|' + b64);
                }

                function harvestOrphanImages() {
                    var imgs = editor.querySelectorAll('img:not([data-mail-id])');
                    for (var i = 0; i < imgs.length; i++) {
                        var img = imgs[i];
                        if (closest(img, '.mail-quote, .mail-signature'))
                            continue;
                        var src = img.getAttribute('src') || '';
                        if (src.indexOf('data:image/') === 0) {
                            img.parentNode && img.parentNode.removeChild(img);
                            pasteDataUrl(src, null);
                        } else if (src.indexOf('blob:') === 0) {
                            (function (node, blobUrl) {
                                fetch(blobUrl).then(function (res) { return res.blob(); }).then(function (blob) {
                                    var reader = new FileReader();
                                    reader.onload = function () {
                                        if (node.parentNode)
                                            node.parentNode.removeChild(node);
                                        pasteDataUrl(String(reader.result), blob.type || 'image/png');
                                    };
                                    reader.readAsDataURL(blob);
                                }).catch(function () {});
                            })(img, src);
                        }
                    }
                }

                editor.addEventListener('paste', function (e) {
                    if (inLockedRegion())
                        return;
                    var clipboard = e.clipboardData;
                    if (!clipboard)
                        return;
                    var items = clipboard.items;
                    var handled = false;
                    if (items) {
                        for (var i = 0; i < items.length; i++) {
                            if (!items[i].type || items[i].type.indexOf('image/') !== 0)
                                continue;
                            e.preventDefault();
                            handled = true;
                            var file = items[i].getAsFile();
                            if (!file)
                                continue;
                            (function (blob) {
                                var reader = new FileReader();
                                reader.onload = function () {
                                    pasteDataUrl(String(reader.result), blob.type || 'image/png');
                                };
                                reader.readAsDataURL(blob);
                            })(file);
                            break;
                        }
                    }
                    if (!handled)
                        setTimeout(function () {
                            harvestOrphanImages();
                            scheduleFormatNotify();
                        }, 0);
                    else
                        scheduleFormatNotify();
                });

                document.addEventListener('selectionchange', function () {
                    saveSelection();
                    scheduleFormatNotify();
                });
                editor.addEventListener('keyup', function () {
                    saveSelection();
                    scheduleFormatNotify();
                });
                editor.addEventListener('mouseup', function () {
                    saveSelection();
                    scheduleFormatNotify();
                });

                document.addEventListener('pointerdown', function (e) {
                    if (!e.target || !e.target.closest)
                        return;
                    if (e.target.closest('#mail-compose-bridge'))
                        return;
                    if (resizableImage(e.target))
                        return;
                    clearSelection();
                });

                editor.addEventListener('dragstart', function (e) {
                    if (resizableImage(e.target))
                        clearSelection();
                });

                editor.addEventListener('contextmenu', function (e) {
                    if (resizableImage(e.target))
                        selectImage(e.target);
                    contextLink = closest(e.target, 'a');
                });

                editor.addEventListener('keydown', function (e) {
                    if ((e.ctrlKey || e.metaKey) && !e.altKey) {
                        var key = e.key ? e.key.toLowerCase() : '';
                        if (key === 'z') {
                            e.preventDefault();
                            document.execCommand(e.shiftKey ? 'redo' : 'undo');
                            return;
                        }
                        if (key === 'y') {
                            e.preventDefault();
                            document.execCommand('redo');
                            return;
                        }
                    }
                    if (e.key === 'Escape' && selectedImg)
                        clearSelection();
                    if ((e.key === 'Delete' || e.key === 'Backspace') && selectedImg && imageId(selectedImg)) {
                        e.preventDefault();
                        postCompose('delete|' + imageId(selectedImg));
                        return;
                    }
                    if (inLockedRegion())
                        return;
                    /* Link before Space/Enter is inserted so createLink cannot
                     * swallow the trailing space (regression of a prior fix). */
                    if (e.key === 'Enter' || e.key === ' ')
                        tryAutoLink(true);
                    if (e.key === 'Tab') {
                        if (!listItem())
                            return;
                        e.preventDefault();
                        document.execCommand(e.shiftKey ? 'outdent' : 'indent');
                    }
                });

                /* Lists need the space already in the DOM; links are handled on keydown. */
                editor.addEventListener('input', function (e) {
                    postCompose('dirty');
                    scheduleFormatNotify();
                    if (e.inputType === 'insertFromPaste') {
                        tryAutoList();
                        tryAutoLink(true);
                        notifyImagePresence();
                        return;
                    }
                    if (e.inputType === 'insertParagraph' || e.inputType === 'insertLineBreak') {
                        tryAutoList();
                        return;
                    }
                    if (e.inputType === 'insertText' && e.data === ' ')
                        tryAutoList();
                });

                notifyImagePresence();
                scheduleFormatNotify();
            })();
        """;
    }

    private static string js_string (string value) {
        var builder = new StringBuilder ("\"");
        int i = 0;
        unichar c;
        while (value.get_next_char (ref i, out c)) {
            switch (c) {
                case '\\':
                    builder.append ("\\\\");
                    break;
                case '"':
                    builder.append ("\\\"");
                    break;
                case '\n':
                    builder.append ("\\n");
                    break;
                case '\r':
                    builder.append ("\\r");
                    break;
                case '<':
                    builder.append ("\\u003c");
                    break;
                default:
                    if (c < 32)
                        builder.append_printf ("\\u%04x", (uint) c);
                    else
                        builder.append_unichar (c);
                    break;
            }
        }
        builder.append_c ('"');
        return builder.str;
    }
}

private GenericArray<File> compose_drop_files (Value value) {
    var files = new GenericArray<File> ();
    if (value.type () == typeof (Gdk.FileList)) {
        unowned Gdk.FileList list = (Gdk.FileList) value.get_boxed ();
        if (list != null) {
            foreach (unowned File file in list.get_files ()) {
                if (file != null)
                    files.add (file);
            }
        }
        return files;
    }

    if (value.holds (typeof (File))) {
        var file = value.get_object () as File;
        if (file != null)
            files.add (file);
    }

    return files;
}

private bool compose_drop_is_external (Gdk.Drop drop) {
    if (drop.get_drag () != null)
        return false;
    var formats = drop.get_formats ();
    return formats.contain_gtype (typeof (Gdk.FileList)) || formats.contain_gtype (typeof (File));
}

private bool compose_is_usable_drop_file (File file) {
    if (!file.is_native ())
        return false;
    var path = file.get_path ();
    if (path == null || !Path.is_absolute (path))
        return false;
    return FileUtils.test (path, FileTest.IS_REGULAR);
}

private GenericArray<File> compose_usable_drop_files (Value value) {
    var files = compose_drop_files (value);
    var usable = new GenericArray<File> ();
    for (uint i = 0; i < files.length; i++) {
        if (compose_is_usable_drop_file (files[i]))
            usable.add (files[i]);
    }
    return usable;
}

private GenericArray<File> compose_usable_files_from_uri_list (Bytes bytes) {
    var usable = new GenericArray<File> ();
    unowned uint8[] data = bytes.get_data ();
    if (data.length == 0)
        return usable;

    var text = (string) data;
    var lines = text.split ("\n");
    for (uint i = 0; i < lines.length; i++) {
        var uri = lines[i].strip ();
        if (uri.length == 0 || uri.has_prefix ("#"))
            continue;
        try {
            var file = File.new_for_uri (uri);
            if (compose_is_usable_drop_file (file))
                usable.add (file);
        } catch (Error e) {
            debug ("Clipboard uri-list entry skipped: %s", e.message);
        }
    }
    return usable;
}

namespace Mail.ComposeExtras {
    public static async void prompt_edit_link (Gtk.Widget parent, ComposeHtmlView view) {
        var current = yield view.query_link_href ();
        var editing = current.length > 0;
        var dialog = new Adw.AlertDialog (
            editing ? _("Edit Link") : _("Add Link"),
            _("Web address")
        );
        var entry = new Gtk.Entry () {
            text = current,
            activates_default = true,
            hexpand = true,
            width_chars = 36,
        };
        entry.add_css_class ("compose-link-entry");

        var schemes = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6) {
            halign = Gtk.Align.START,
        };
        schemes.append (link_scheme_chip ("https://", entry));
        schemes.append (link_scheme_chip ("mailto:", entry));

        var box = new Gtk.Box (Gtk.Orientation.VERTICAL, 8) {
            hexpand = true,
        };
        box.append (schemes);
        box.append (entry);
        dialog.extra_child = box;
        dialog.add_response ("cancel", _("Cancel"));
        dialog.add_response ("apply", editing ? _("Save") : _("Add"));
        dialog.set_response_appearance ("apply", Adw.ResponseAppearance.SUGGESTED);
        dialog.default_response = "apply";
        dialog.close_response = "cancel";

        Idle.add (() => {
            entry.grab_focus ();
            entry.set_position (-1);
            return Source.REMOVE;
        });

        var response = yield dialog.choose (parent, null);
        if (response != "apply")
            return;
        var href = ComposeHtmlView.normalize_link_href (entry.text);
        if (href.length == 0)
            return;
        view.apply_link (href);
    }

    private static Gtk.Widget link_scheme_chip (string scheme, Gtk.Entry entry) {
        var button = new Gtk.Button.with_label (scheme) {
            focus_on_click = false,
            valign = Gtk.Align.CENTER,
        };
        button.add_css_class ("flat");
        button.add_css_class ("pill");
        button.add_css_class ("compose-link-scheme");
        button.clicked.connect (() => {
            apply_link_scheme_prefix (entry, scheme);
            entry.grab_focus ();
            entry.set_position (-1);
        });
        return button;
    }

    private static void apply_link_scheme_prefix (Gtk.Entry entry, string scheme) {
        var text = entry.text.strip ();
        if (text.has_prefix ("https://"))
            text = text.substring ("https://".length);
        else if (text.has_prefix ("http://"))
            text = text.substring ("http://".length);
        else if (text.has_prefix ("mailto:"))
            text = text.substring ("mailto:".length);
        else if (Regex.match_simple ("^[a-zA-Z][a-zA-Z0-9+.-]*:", text)) {
            var colon = text.index_of_char (':');
            text = text.substring (colon + 1);
            if (text.has_prefix ("//"))
                text = text.substring (2);
        }
        entry.text = scheme + text;
    }

    public static async void prompt_insert_image (Gtk.Widget parent, ComposeHtmlView view) {
        var dialog = new Gtk.FileDialog () {
            title = _("Insert Image"),
        };
        var images = new Gtk.FileFilter ();
        images.name = _("Images");
        images.add_mime_type ("image/png");
        images.add_mime_type ("image/jpeg");
        images.add_mime_type ("image/webp");
        var filters = new GLib.ListStore (typeof (Gtk.FileFilter));
        filters.append (images);
        dialog.filters = filters;
        dialog.default_filter = images;

        try {
            var file = yield dialog.open (parent.get_root () as Gtk.Window, null);
            if (file == null)
                return;
            var info = yield file.query_info_async (
                FileAttribute.STANDARD_DISPLAY_NAME + "," + FileAttribute.STANDARD_CONTENT_TYPE,
                FileQueryInfoFlags.NONE,
                Priority.DEFAULT,
                null
            );
            string? etag;
            var bytes = yield file.load_bytes_async (null, out etag);
            bool uncertain;
            unowned uint8[] data = bytes.get_data ();
            var mime = ContentType.guess (info.get_display_name (), data, out uncertain);
            if (mime == null || mime.length == 0)
                mime = info.get_content_type ();
            if (mime != null && mime.length > 0)
                mime = ContentType.get_mime_type (mime) ?? mime;
            if (mime == null || mime.length == 0)
                mime = "image/jpeg";
            view.insert_image (bytes, mime, info.get_display_name ());
        } catch (Error e) {
            if (e is IOError.CANCELLED || e is Gtk.DialogError.DISMISSED)
                return;
            warning ("Could not insert image: %s", e.message);
        }
    }
}
