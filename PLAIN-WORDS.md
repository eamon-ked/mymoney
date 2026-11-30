# Plain words

## Nokael language rules

**Never sacrifice meaning to get fewer words.** Each line is as short as it can be while still saying exactly
what the app does, what the person needs to do, and what happens to their money.

**Make no promise the code can't guarantee.** Before a line says "never", "always", "only" or "nothing",
check the code that makes it true.

**Voice.** The app sounds like a knowledgeable person helping someone with their money, not an accountant.

**Safe to spend, one definition everywhere:** money in your spending accounts, minus bills due before payday
and money you've set aside. "Set aside" covers savings, the extra amount kept, and categories with
"stays put aside" on. The ordinary budget is not taken off again.

Nokael Money is for everyone who speaks English, including people who did not study for long.
Every word on screen should be easy on the first read.

## Rules

1. Keep sentences short, under 12 words where you can. Say one idea in each sentence.
2. Use common words. Talk to the person as "you".
3. Say what to do, not how the app works inside.
4. Leave out idioms ("give it a job"), short forms ("est.") and money jargon ("commitments", "reconcile", "liability").
5. Use one name for one thing, everywhere. If Home calls it "To do", Help calls it "To do" too.
6. Show numbers as numbers. "3 bills", not "three bills".
7. Write buttons as an action: "Add a bill", "Save balance".

## Words we use

| Instead of | Say |
|---|---|
| Entry, transaction | Item (or payment / income when it's clearly one direction) |
| Record payment | Mark as paid (bills only) · Add payment (a card or loan) |
| Record transfer | Add a transfer |
| Recorded | Saved |
| Privacy Mode | Hide amounts · "Amounts hidden." |
| Archive account, Archived, Restore account | Move to closed accounts, Closed accounts, Reopen account |
| Net worth | Total after debts |
| Money put aside (savings goals) | Savings |
| Unused credit | Isn't money you have (never "borrowed money") |
| Reserved (bills, goals and extra money together) | Kept back |
| Release this money | Make this money available |
| Check against a statement, reconcile | Check the balance |
| Correct and confirm | Save balance |
| Starting amount, starting balance | Opening balance: "How much was in this account when you added it" |
| Commitments, obligations | Bills and payments (not just "bills", when loans are included) |
| Allocate, give it a job, unassigned | Plan it, not planned yet |
| Buffer, safety buffer | Extra money kept back |
| est. | about |
| OFX, Private Cloud Compute, larger model | Leave out |
| Outstanding | Still to pay |
| Spendable | You can spend |
| Needs you, To check | To do |

Say only what the app really does. Money put aside is still in the bank and can be spent there,
so write "It won't count towards Safe to spend", never "you can't spend it".
For savings, say plainly: "You can only put aside money that is already in this account."

When there isn't enough money, say how much more is needed and by when:
"You need $419.50 more to pay your bills before payday." Don't show a minus sign or say "short" or "covered".

Amounts use the local sign and drop ".00" on whole amounts: "$3,250", "£20", "AED 12,000", "$45.50".
Every screen gets this from `AppModel.money`, so never format an amount on a screen by hand.

Important screens have a Listen button that reads the words out loud. When you add a Help topic or a
Start here step, read it out loud once: if it sounds odd, rewrite it.

"Safe to spend" stays, with a small "s". It is the app's main idea. Use the one definition above.
Keep "over budget".

## Changing words safely

Only change text that people see and that the app never reads back. Never rename any of these:

- Accessibility identifiers, sheet and route names, enum cases, or settings keys.
- Text that is saved into the data: memos such as "Saving for …", audit lines, category and group names.
- Siri and App Shortcuts phrases, or notification action names.
- Words the app matches: bank-message keywords, statement column names, AppGuide `keywords` (add new words, keep the old ones), and Ask or Intelligence prompts.
- Labels that code compares, such as `Pills` options that are read back as values.

When AppGuide steps name a button, change the button and the step together.
