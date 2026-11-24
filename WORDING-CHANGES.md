# Wording changes

Applied on 22 Nov 2026, with the review's corrections. Where this list and PLAIN-WORDS.md differ,
PLAIN-WORDS.md wins: "Check the balance", "Starting balance", "Save balance", "Make this money
available", "Kept back", "Extra money kept back", "bills and payments", and "It won't count towards
Safe to spend" in place of "you can't spend it".

These changes only touch the words people see.
Every line here is display text: the app never reads it back, saves it, or matches against it.
Accessibility identifiers stay as they are, so the tests and the video recordings keep working.

✅ = display only, safe to change.

## Home

| Where | Now | Becomes |
|---|---|---|
| RedesignTabs.swift:258 | Reserved | Put aside |
| RedesignTabs.swift:280 (section title) | Needs you | To do |
| RedesignTabs.swift:369 | Your commitments are covered. This is yours to spend. | Your bills are covered. You can spend this. |
| RedesignTabs.swift:1198 | {x} reserved for unpaid commitments | {x} kept for bills not paid yet |
| RedesignTabs.swift:695 | Rent, phone, a loan: they're set aside before you see what's safe to spend. | Rent, phone, a loan. The app keeps money ready for them. |
| RedesignTabs.swift:638 | Kept twice, the money is set aside twice. | If you keep both, the money is put aside twice. |

## Safe to spend breakdown (RedesignSheets.swift)

| Where | Now | Becomes |
|---|---|---|
| :354 | A clearer picture of what you can comfortably spend, after your upcoming commitments. | What you can spend after the bills and payments that are coming. |
| :383 | Less unpaid commitments | Minus bills not paid yet |
| :387 | Less money set aside | Minus money put aside |
| :397 | Less your safety buffer | Minus your safety money |
| :403 | Safety buffer (kept back every time) | Safety money (always kept back) |
| :436 | Your commitments are more than your spendable money. | Your bills are more than the money you can spend. |

## Sheet titles (RedesignSheets.swift)

| Where | Now | Becomes |
|---|---|---|
| :67 | Check against a statement | Fix the balance |
| :69 | Starting amount | Balance when you started |
| :86 | Set money aside / Money set aside | Put money aside |

## Accounts (RedesignAccounts.swift)

| Where | Now | Becomes |
|---|---|---|
| :195 | Money here can be given a job in Budget. | You can plan this money in Budget. |
| :248 (More menu) | Check against a statement | Fix the balance |
| :254 (More menu) | Fix starting amount | Fix the balance when you started |
| :322 | …already included in your upcoming commitments. | …already counted in your bills. |
| :821 (button) | Correct and confirm | Fix it |
| :896 | What {name} held when you added it. Fix it if it was typed wrong; everything since stays as it is. | How much {name} had when you added it. Change it if it was typed wrong. Everything after stays the same. |
| :898 | Starting amount in {cur} | Balance when you started, in {cur} |
| :928 (toast) | Starting amount fixed. | Balance fixed. |
| Tabs.swift:109, Kit.swift:441 | Outstanding balance | Still to pay |

## Goals and money put aside (RedesignBudget.swift, RedesignTabs.swift)

| Where | Now | Becomes |
|---|---|---|
| Budget:226 | For essentials like groceries: what's left in the budget stays set aside. | For things you need, like groceries. What's left stays kept for them. |
| Budget:437 | Amount set aside, in {cur} | Amount to put aside, in {cur} |
| Budget:449 | It stays in the account, but isn't counted as safe to spend. You can't set aside more than the account holds. | It stays in the account, but you can't spend it. You can't put aside more than the account has. |
| Budget:454 | Release this money | Stop putting this aside |
| Budget:456–458 | Release {name}? / Release / Released. The money is spendable again. | Stop putting {name} aside? / Stop / Done. You can spend this money again. |
| Budget:497 (toast) | Money set aside. | Money put aside. |
| Budget:536 | …not yet set aside, and {x} of bills waiting on it. | …not put aside yet. {x} of bills will come out of it. |
| Budget:546 | …stays in {account} and becomes spendable. | …stays in {account}. You can spend it again. |
| Tabs:1076 (Add menu) | Money set aside | Put money aside |
| Tabs:1110 | Set aside | Put aside |

## Bills and Insights

| Where | Now | Becomes |
|---|---|---|
| RedesignBills.swift:353 (toast) | Bill added to your upcoming commitments. | Bill added. |
| RedesignInsights.swift:100 | Your cash covers your recorded commitments, leaving… | Your money covers your bills, leaving… |
| RedesignInsights.swift:77 | …{x} outstanding. Any credit still available to borrow is excluded from safe to spend. | …{x} still to pay. Money you could still borrow on it is not counted as yours. |
| RedesignInsights.swift:544 | From your spendable accounts… Day-to-day spending isn't included. | From the accounts you spend from… Everyday spending is not included. |
| RedesignInsights.swift:946–950 (FAQ) | Your spendable cash … buffer … unpaid commitments | Same meaning, in short sentences with the new words |

## In-app Help (AppGuide.swift)

| Where | Now | Becomes |
|---|---|---|
| :77, :85 | …appears on Home under Needs you. | …appears on Home under To do. |
| :120 | …tap More, then Check against a statement. | …tap More, then Fix the balance. |
| :148 | Bills are set aside from safe to spend before they're due. | The app keeps money ready for bills before they're due. |
| :170 | …or More, then Fix starting amount. | …or More, then Fix the balance when you started. |
| :178 | …minus bills…, money set aside and what's left in your budget categories. | Same, with "money put aside". |
| RedesignEntry.swift:136 | …choose Check against a statement. | …choose Fix the balance. |

The keywords lists keep their old words, such as "reconcile" and "set aside", so a search for them still finds the right topic.

## Left as they are, on purpose

| Where | Why |
|---|---|
| "Transfer" in the + menu, the entry Pills and the Activity filter (RedesignEntry.swift:96–98, RedesignTabs.swift:1256/1275) | Code reads these labels back as values. Changing them safely needs its own change, with a test. |
| "To check: …" in CaptureTrace.swift | This text is saved with each automatic capture. |
| "Saving for {name}", "Transfer to {name}", "… set aside" audit lines (LedgerStore.swift, EntryForm.swift) | Saved into your data. |
| FinanceDigest.swift ("set aside", "spendable") | This is what Intelligence reads, not what people see. |
| "Transfers" category group (Records.swift:471) | It's a saved name. |
| "Archive account" / "Archived" | Hide would suggest the account is only hidden from view, but archiving also takes its money out of the totals. |
| "Safe to spend" | The app's main idea. |

## Also changing, if you OK "To do"

| Where | Now | Becomes |
|---|---|---|
| RedesignEntry.swift:794, RedesignFlows.swift:788/1151 (toasts) | …on To check… | …on To do… |
