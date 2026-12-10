# Supabase setup

One-time setup of the sync server. All devices sign in to the same project
with the same user.

1. Create a project at <https://supabase.com/dashboard> (free plan is
   enough; pick a nearby region, e.g. Frankfurt).
2. **SQL Editor → New query**: paste [`schema.sql`](schema.sql) and run it.
3. **Authentication → Users → Add user → Create new user**: your email and a
   password, with *Auto Confirm User* ticked.
4. **Authentication → Sign In / Providers**: turn off *Allow new users to
   sign up*, so nobody else can create an account in the project.
5. **Project Settings → API Keys** (or *Connect*): copy the Project URL and
   the publishable key (`sb_publishable_…`, or the legacy `anon` key).
   Never use the `secret` / `service_role` key in the app.
6. In the app, click the sync tile at the bottom of the sidebar and sign
   in with the URL, the key, the email and the password.

The URL, key and session are stored in the app's local preferences, never
in the repository. Free projects pause after a week without use; resume them
from the dashboard.
