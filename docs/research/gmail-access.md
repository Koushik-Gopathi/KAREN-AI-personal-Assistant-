# How can Karen read Gmail without signing in again every week?

Research for issue #12 (child of map #6). Researched 2026-12-15 against Google's own docs.

Setting: one person reads their own personal Gmail (an @gmail.com account) from Karen, a Python app on their Windows laptop.

## Answer

**Use the Gmail API with an OAuth client created in Google's new "Personal" mode (user type), and request only `gmail.readonly`.**

The 7-day expiry in the question applies only to *External* projects in *Testing* status. Personal mode is a separate user type for apps that only their creator uses. It is "not subject to the OAuth user cap or 7-day test user token expiration", needs no app verification, and shows no "unverified app" screen. Karen signs in once and keeps a refresh token in `token.json`. That token lasts until the user changes their Google password, revokes access, or Karen goes six months without using it.

Use **IMAP + an app password** as the fallback if Personal mode doesn't work for this account. It also lasts until the next password change, but it gives full mail access with no read-only option, and Google says app passwords "aren't recommended".

**Don't read Gmail's web page** in Karen's Chrome window as the main way in. It breaks whenever Gmail changes its page. It also runs into Google's automation rules: the sign-in block for automated browsers, Gmail's `robots.txt`, and the Terms of Service.

## Facts the answer rests on

1. **The 7-day expiry applies only to External + Testing.** A project with an External user type and Testing publishing status "is issued a refresh token expiring in 7 days", unless it asks only for name/email/profile. Test users' authorizations "will expire seven days from the time of consent".
   Sources: [Using OAuth 2.0 to Access Google APIs - Refresh token expiration](https://developers.google.com/identity/protocols/oauth2#expiration), [Manage App Audience](https://support.google.com/cloud/answer/15549945)
2. **`gmail.readonly` is a restricted scope.** All the Gmail read scopes (`gmail.readonly`, `gmail.metadata`, `https://mail.google.com/`) are restricted. A public app that uses them needs restricted-scope verification, plus a security assessment if the data is stored on or sent through servers.
   Source: [Choose Gmail API scopes](https://developers.google.com/workspace/gmail/api/auth/scopes)
3. **Personal mode removes the problem for a single-user app.** Google lists "Personal use" as an exception to verification. It covers a personal script, CLI integration or personal AI agent that only you use. Personal projects:
   - only allow the one Google Account that created them (anyone else gets `client_user_mismatch`)
   - "are not subject to the OAuth user cap or 7-day test user token expiration"
   - "do not display the unverified app screen"
   - "do not require OAuth app verification"

   The choice is one-way: an existing External or Internal project can't be switched to Personal, and a Personal project can't be switched back. Setup is done on the Personal mode onboarding page, which also creates the OAuth client.
   Sources: [Submit for brand verification - Exceptions / Personal use](https://developers.google.com/identity/verification/authentication-verification), [Manage App Audience - Personal](https://support.google.com/cloud/answer/15549945#user-type-personal), onboarding page `https://console.developers.google.com/auth/overview/personal`
4. **A refresh token still stops working in a few cases, whatever the mode.** These are:
   - the user revokes access
   - it goes unused for six months
   - "the user changed passwords and the refresh token contains Gmail scopes"
   - more than 100 refresh tokens exist for one account on one client; the oldest is then dropped silently, so Karen should keep reusing one `token.json` and not re-authorize again and again

   Source: [Using OAuth 2.0 - Refresh token expiration](https://developers.google.com/identity/protocols/oauth2#expiration)
5. **App passwords:**
   - They need 2-Step Verification.
   - They aren't offered when 2SV uses only security keys, for work or school accounts, or with Advanced Protection.
   - They are revoked whenever the Google password changes.
   - Google says they "aren't recommended and are unnecessary in most cases".

   IMAP itself is always on for personal accounts: the on/off setting went away in January 2025.
   Sources: [Sign in with app passwords](https://support.google.com/accounts/answer/185833), [Add Gmail to another email client](https://support.google.com/mail/answer/7126229)

## Comparison

| | Gmail API + OAuth (Personal mode) | IMAP + app password | Gmail web page in Karen's Chrome (CDP) |
|---|---|---|---|
| **Setup** | 1. Create a Cloud project with the Personal-mode onboarding page (this makes the OAuth client).<br>2. Enable the Gmail API.<br>3. `pip install google-api-python-client google-auth-httplib2 google-auth-oauthlib`.<br>4. Run once and approve in the browser; this writes `token.json`. | 1. Turn on 2-Step Verification.<br>2. Create an app password.<br>3. Use `imaplib.IMAP4_SSL("imap.gmail.com")` and `login(address, app_password)`. | Already possible with `browser.py`: the user signs in to Gmail once in Karen's Chrome profile (`--user-data-dir`), then Karen reads the DOM over CDP. |
| **How long access lasts** | Until a password change, revocation, or 6 months without use. The 7-day limit doesn't apply. | Until the next Google password change, or until the user deletes the app password. | Until the Gmail session cookie expires or Google asks for a sign-in again; how long that takes isn't documented. |
| **Read-only possible?** | Yes: the `gmail.readonly` scope is enforced by Google. `gmail.metadata` gives headers only. | No. The app password gives full IMAP access. The client can only *choose* not to change anything (`select(readonly=True)`, which sends EXAMINE). Even IMAP with OAuth (XOAUTH2) needs the full `https://mail.google.com/` scope. | No. Karen holds a fully signed-in session. |
| **What breaks** | <ul><li>Password change, revocation, or 6 months unused: Karen must sign in again.</li><li>If the project is set up as External + Testing instead of Personal, the token expires every 7 days.</li><li>Personal mode is a one-way choice, so start with a fresh project.</li></ul> | <ul><li>Password change revokes the app password.</li><li>App passwords disappear if 2SV is security-key-only or Advanced Protection is on.</li><li>Google discourages app passwords and has already ended plain username+password sign-in for third-party apps.</li></ul> | <ul><li>Gmail markup changes break the parsing.</li><li>Google may refuse sign-in from a browser "controlled through software automation".</li><li>Gmail's `robots.txt` disallows everything except the root pages, and the Terms of Service forbid automated access that violates such instructions.</li><li>Since Chrome 136, CDP only works with a non-default `--user-data-dir`. Karen already uses one.</li></ul> |
| **Google's stance** | The supported path; Google recommends moving to the Gmail API when full mail access isn't needed. | Allowed but discouraged. | Against the robots.txt + ToS automated-access clause. |
| **Verdict** | **Recommended** | Fallback | Avoid for reading mail |

## Notes for implementation

- Store `token.json` next to Karen's other local state and keep it out of git. It is a long-lived credential for the user's mailbox.
- Reuse the same token: refresh it, don't re-authorize. Each new consent counts toward the limit of 100 refresh tokens per client, and going over it silently invalidates the oldest token.
- Handle `invalid_grant` on refresh by saying "I need you to sign in to Gmail again" and running the browser consent flow again. This is the only expected re-sign-in, and it should follow a password change.
- Never paste the app password or OAuth client secret into chat or logs. An installed-app client secret is not truly secret, but it shouldn't be published.

## Open uncertainty

- **Is Personal mode available to every @gmail.com account in the console right now?** Google's docs describe Personal mode and link its onboarding page, but this wasn't checked by signing in to the console.
  - A Google developer-forum thread from October 2026 (unanswered) describes a personal-use *External/Testing* desktop app whose "Publish app" button stayed disabled. That was a different path: trying to move an External app to production. It suggests the old "publish an unverified app to production" workaround is unreliable, which is one more reason to prefer Personal mode.
  - Source: [discuss.google.dev thread](https://discuss.google.dev/t/private-use-desktop-oauth-app-cannot-leave-testing-publish-app-disabled/406968)
- **If Personal mode turns out to be unavailable:** fall back to IMAP + app password, with read-only enforced in Karen's code. Don't fall back to Testing mode with weekly re-consent.

## Sources

- Google Identity: [Using OAuth 2.0 to Access Google APIs](https://developers.google.com/identity/protocols/oauth2) (refresh token expiration)
- Google Cloud Help: [Manage App Audience](https://support.google.com/cloud/answer/15549945) (Testing, In production, Personal user type)
- Google Identity: [Submit for brand verification](https://developers.google.com/identity/verification/authentication-verification) (exceptions, personal use)
- Google Cloud Help: [Unverified apps](https://support.google.com/cloud/answer/7454865), [When verification is not needed](https://support.google.com/cloud/answer/13464323)
- Gmail API: [Choose Gmail API scopes](https://developers.google.com/workspace/gmail/api/auth/scopes), [Python quickstart](https://developers.google.com/workspace/gmail/api/quickstart/python), [IMAP/SMTP XOAUTH2](https://developers.google.com/workspace/gmail/imap/xoauth2-protocol)
- Google Account Help: [Sign in with app passwords](https://support.google.com/accounts/answer/185833), [Browser sign-in requirements](https://support.google.com/accounts/answer/7675428)
- Gmail Help: [Add Gmail to another email client](https://support.google.com/mail/answer/7126229)
- Chrome: [Changes to remote debugging switches (Chrome 136)](https://developer.chrome.com/blog/remote-debugging-port)
- Google [Terms of Service](https://policies.google.com/terms) (effective 2026-07-30), `https://mail.google.com/robots.txt`
- Python: [`imaplib.IMAP4.select(readonly=True)`](https://docs.python.org/3/library/imaplib.html#imaplib.IMAP4.select)
