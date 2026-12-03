# Customer-Churn-And-Retention-Analysis

<p align="center">
  <a href="#dashboard-preview"><img src="https://readme-typing-svg.demolab.com/?font=Fira+Code&amp;size=19&amp;pause=1600&amp;color=168A82&amp;center=true&amp;vCenter=true&amp;width=700&amp;lines=Where+do+new+users+drop+off%3F;Which+users+come+back+next+month%3F;How+much+recurring+revenue+is+lost%3F" alt="Where do new users drop off? Which users come back next month? How much recurring revenue is lost?" /></a>
</p>

<p align="center">
  <img src="https://img.shields.io/badge/Python-pandas-3776AB?style=flat-square" alt="Python and pandas" />
  <img src="https://img.shields.io/badge/MySQL-8.0%2B-075985?style=flat-square" alt="MySQL 8.0 or later" />
  <img src="https://img.shields.io/badge/Tableau-3%20dashboards-168A82?style=flat-square" alt="Three Tableau dashboards" />
</p>

A subscription app can gain active users and still lose paying customers. This project follows users from signup and their first message through repeat activity, paid conversion, cancellation, and payment recovery. It combines Python data cleaning, 15 MySQL business questions, and three Tableau dashboards to help product and billing teams decide where to investigate first.

**Reporting period:** November 2025 through October 2026 · **Currency:** Indian rupees (INR)

[Dashboard preview](#dashboard-preview) · [Findings](#september-2026-findings) · [Metric definitions](#metric-definitions) · [How to run](#how-to-run-the-project)

## Dashboard preview

### Retention Overview

[![Retention Overview dashboard](Tableau/Retention%20Overview.png)](Tableau/Retention%20Overview.png)

### Onboarding & Engagement

[![Onboarding & Engagement dashboard](Tableau/Onboarding%20%26%20Engagement.png)](Tableau/Onboarding%20%26%20Engagement.png)

### Subscriptions & Revenue

[![Subscriptions & Revenue dashboard](Tableau/Subscriptions%20%26%20Revenue.png)](Tableau/Subscriptions%20%26%20Revenue.png)

[Open the packaged Tableau workbook](Tableau/Customer%20Churn%20%26%20Retention%20Analysis.twbx)

| Dashboard | What you can explore |
|---|---|
| **Retention Overview** | Compare new and returning active users, track prior-month retention and reactivation, and see which signup cohorts, platforms, or acquisition channels lose users. |
| **Onboarding & Engagement** | Follow the first-week signup → profile → message funnel. Compare retention by early feature use and notification frequency, and inspect activity before inactivity. |
| **Subscriptions & Revenue** | Compare paid conversion by acquisition channel, churn by plan and billing interval, reasons subscriptions end, lost monthly recurring revenue, and failed-invoice recovery. |

Use **Selected Month** to change the KPI cards and monthly breakdowns. The trend charts retain the reporting history so a selected month can be compared with earlier months.

## September 2026 findings

September provides a full 30-day follow-up window for its signup cohort. That makes it a useful month for reading conversion alongside onboarding and billing outcomes.

| Business question | Result |
|---|---|
| Who was active? | **2,321** monthly active users. **576** signed up in September and **1,745** had signed up earlier. |
| How many August users returned? | **1,410 of 2,199 (64.1%)** were active again in September. |
| Where did onboarding lose users? | Of **583** eligible signups, **457** completed a profile and **312** reached their first message in the ordered first-week funnel. The larger drop was **145 users** between profile completion and first message, compared with **126** before profile completion. |
| How many new users became paying customers? | **170 of 583 (29.2%)** started paying within 30 days. Referral converted **39 of 117 (33.3%)**, compared with **23 of 100 (23.0%)** for social. |
| Why did paid subscriptions end? | **90** ended through customer cancellation and **29** through payment failure. Paid subscriber churn was **119 of 984 (12.1%)**. |
| Which plan accounted for more lost recurring revenue? | Pro accounted for **₹35,940** and Plus for **₹17,641**, totaling **₹53,581** in lost monthly recurring revenue. Pro and Plus had almost the same number of ended subscriptions (**60** and **59**). |
| How much did payment retries recover? | **66 of 94 (70.2%)** eligible initially failed invoices were recovered within three days, totaling **₹28,134**. |

### Decisions these findings support

- **Onboarding:** Test a first-message prompt immediately after profile completion. Measure first-week messaging among eligible signups and compare subsequent retention across test groups.
- **Subscription retention:** Review cancellation feedback from Pro subscribers. Pro contributed roughly two-thirds of lost monthly recurring revenue despite accounting for about half of ended subscriptions.
- **Billing:** Inspect failure codes for the **28** eligible invoices still unpaid after the recovery window. Use those patterns to decide where a payment-method update prompt or retry change is worth testing.

## Data and workflow

| Cleaned table | Rows | Unit of analysis |
|---|---:|---|
| Users | 6,500 | One user, with signup date, platform, and acquisition channel |
| App events | 260,085 | One timestamped user event |
| Subscriptions | 1,841 | One subscription, including plan, billing interval, and paid-access dates |
| Payment attempts | 7,116 | One attempt to collect an invoice, including retries |

**Python** standardizes labels and timestamps, handles missing values, removes duplicate rows, and checks identifiers. **MySQL** uses joins, aggregations, common table expressions, and window functions to answer the business questions. **Tableau** presents the findings across **23 worksheets**.

Users link to events and subscriptions through `user_id`. Subscriptions link to payment attempts through `subscription_id`. Payment recovery is calculated per `invoice_id` so multiple retries count toward one invoice. Revenue is aggregated at subscription level to avoid multiplying it across app events.

## Metric definitions

| Metric | How it is measured |
|---|---|
| Monthly active users | Distinct users who viewed the feed, completed a profile, sent a message, visited a group, or created a post during the month. |
| Prior-month retention | Users active in both months divided by users active in the previous month. A user who signed up earlier can be a returning active user even if they skipped the previous month. |
| Newly inactive users | Users who reached 30 days without another meaningful action during the selected month. |
| 30-day reactivation | Eligible newly inactive users who returned within the next 30 days divided by newly inactive users with a complete follow-up window. |
| 30-day paid conversion | Eligible signups who started paying within 30 days divided by signups with a complete 30-day observation window. |
| Paid subscriber churn | Subscribers with paid access at month start who had lost all paid access by month end, divided by opening paid subscribers. A cancellation request can precede the actual end of access. |
| Lost monthly recurring revenue (MRR) | Monthly-equivalent recurring value of ended subscriptions. Annual prices are divided by 12. |
| Failed-invoice recovery | Eligible initially failed invoices that succeeded on retry within three days, divided by all eligible initially failed invoices. |

**Reading the results:** The October dataset ends on 31 October, so only **16** October signups had a full 30 days of follow-up. Read that month's **37.5%** paid conversion alongside its count of **6 of 16**. For notification analysis, a return requires a meaningful user action. Differences between notification groups describe an association and require a controlled test to estimate impact.

## Repository guide

| Folder | Contents |
|---|---|
| [Raw_Data](Raw_Data/) | Original CSV inputs |
| [Jupiter_Notebook](Jupiter_Notebook/) | Data cleaning and exploratory analysis notebooks |
| [Cleaned_Data](Cleaned_Data/) | Cleaned tables used for analysis |
| [SQL](SQL/) | Table setup, import guidance, and business analysis queries |
| [Figures](Figures/) | Charts exported during exploratory analysis |
| [Tableau](Tableau/) | Tableau workbook and dashboard preview |

## How to run the project

1. **Clone and open the repository.**

   ```bash
   git clone https://github.com/bhival/Customer-Churn-And-Retention-Analysis.git
   cd Customer-Churn-And-Retention-Analysis
   ```

2. **Run the notebooks.** Install the Python dependencies below, then open the notebooks in VS Code or Jupyter. Run the data-cleaning notebook first and the EDA notebook second. Keep the folder names as shown above so the relative paths resolve.

   ```bash
   python3 -m pip install pandas matplotlib jupyter
   ```

3. **Run the SQL analysis.** In MySQL Workbench, run the table setup script from the SQL folder. Import the four cleaned CSVs into their matching tables using the Table Data Import Wizard. Check the row counts against the table above, run the shared setup views, then execute the numbered business queries.
4. **Explore the dashboards.** Open the packaged `.twbx` workbook from the Tableau folder in Tableau Desktop or Tableau Public Desktop. Select **September 2026** to reproduce the findings above. The dashboard preview is also available directly on this page.

---

**Author:** [Bhival](https://github.com/bhival)
