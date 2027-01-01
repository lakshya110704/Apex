# Apex Privacy Policy

Last updated: 2027-01-02

Apex is a personal app. It has no account, no developer server, no analytics, no advertising and no tracking. This policy says what the app reads, where it goes and how to stop it.

## What stays on your device

Apex stores your name, XP and streaks, workouts, meals (including meal photos), daily plans, check-ins, focus sessions, weigh-ins you type, your coach chat history and the goals and notes the coach remembers in an on-device database. Your Google AI key is stored in the iOS Keychain on this device only. Nothing here is sent to the developer.

## What the app reads

- **Apple Health (read only):** workouts, heart rate, resting heart rate, heart rate variability, active and basal energy, steps, walking and running distance, sleep, activity rings, VO2 max, respiratory rate, body weight and mindful minutes. Apex never writes to Health.
- **Sleep times and goals you type:** your usual wake and bed times, last night's times when Health has none, and your goals. Kept on your phone and sent to your AI provider with plan and coach requests.
- **Calendar:** today's event titles, times and calendar names.
- **Camera and photo library:** only the meal photos you choose to take or pick.
- **GitHub (optional):** if you sign in to GitHub in Settings, Apex reads your account name and today's commits in the repositories you installed its GitHub App on, private ones included. The app can only read. The sign-in token is stored in the iOS Keychain on this device only. Sign out in Settings to remove it, and revoke access any time in your GitHub settings.

You can turn off any of these permissions in iOS Settings.

## What is sent to your AI provider (only if you allow it)

AI features are off until you pick a provider in Settings, add your own API key and turn on sharing for that provider. You can choose Google Gemini, OpenAI or Anthropic Claude. When sharing is on, and when you use an AI feature (daily plan, coach chat, meal analysis, gym weights), Apex sends a request straight from your phone to the provider you chose, containing some or all of:

- a summary of your health and activity numbers listed above
- your logged workouts and meals for the day, and a weigh-in you typed in Apex in the last week
- for the daily plan and coach chat: your last three sessions of each lift (up to 12 exercises), with weights, reps, how they felt and your best
- today's calendar event titles and times
- GitHub commit counts and repository names (private repository names included), if you are signed in
- your chat messages from today, a short recap of your coach chats from the last three days you chatted, and the goals and notes saved in Coach Memory (coach chat and gym weights)
- meal photos or meal descriptions you submit
- for gym weights, on a gym day: your recent sets for each lift and how they felt, your training plan's session and rules, sleep, heart rate variability, energy and body weight, tennis from the last week, what is planned in the next few days, and the goals and notes saved in Coach Memory

If Claude has a key and sharing is on, the gym weights request goes to Anthropic even when another provider is selected for everything else.

Requests use your own API key, so the provider handles this data under the terms that apply to that key. Please read the provider's terms. The developer of Apex does not receive this data. Sharing is a separate switch for each provider, and each one is off until you turn it on.

## Optional local AI

If you choose Local (Ollama) and enter a server address, text requests (coach, daily plan, text meal estimates, gym weights) go to that server on your own network instead of a cloud provider. They contain the same kinds of data as above. Meal photo analysis is not available with a local model.

## Not medical advice

Calorie, macro, recovery and coaching output is an AI estimate based on the data you log. It is not medical, dietary or professional advice.

## Your controls

- Turn off sharing for a provider in Settings at any time. No request goes to that provider while it is off.
- Remove a provider's API key by clearing its key field in Settings and saving. Keys are stored in the iOS Keychain on this device only.
- Delete a workout or meal by long-pressing it in the app.
- Make a backup file in Settings to keep a copy of what you logged. It is not encrypted and goes only where you send it. Keys, sign-ins and meal photos are left out.
- Open Coach Memory (the brain button on the Coach tab) to forget a single goal or note, all past chats, or everything the coach remembers.
- Deleting the app removes the on-device database.
- Data already sent to a provider is outside the app's control; see that provider's terms.

## Children

Apex is not directed at children.

## Contact and changes

Questions or issues: https://github.com/lakshya110704/Apex/issues. If this policy changes, the date above changes and the new version is published in this repository.
