[CCode (cprefix = "", lower_case_cprefix = "", cheader_filename = "config.h")]
namespace Config {
    public const string APP_ID;
    public const string APP_NAME;
    public const string RESOURCE_PATH;
    public const string GETTEXT_PACKAGE;
    public const string LOCALEDIR;
    public const string PACKAGE_VERSION;
    public const string VERSION;
    public const string PROFILE;
}

[CCode (cheader_filename = "week-start.h", cname = "letter_first_weekday")]
public int letter_first_weekday ();
