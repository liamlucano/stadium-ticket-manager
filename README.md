# Stadium Ticket Manager

Gateside is the frontend for a CS311 PostgreSQL project. Customers can search upcoming events, choose a seat, make a demo booking, and cancel before the event starts. The Past events page shows sales, refunds, and attendance for completed events. **NOT A FINISHED PRODUCT.**

## 1. Create the database in pgAdmin 4

1. Connect to your PostgreSQL server in pgAdmin 4. Right-click **Databases → Create → Database**, name it `stadium_ticket_manager`, and save.
2. Right-click **stadium_ticket_manager → Query Tool**. Make sure the database name in the tab is `stadium_ticket_manager`.
3. Open `sql/Schema_Structure.sql` in the Query Tool and run it. It creates seven tables, a unique index for active bookings, three reporting views, an automatic refund trigger, and a check-in stored procedure.
4. Open and run `Table_Values.sql` in the same database. Run the schema and seed files once in a fresh database. The seed creates four upcoming and four completed events relative to when it runs.
5. Open and run `sql/03_reports.sql` and/or `Report.sql`. Highlight and run one SELECT at a time to see each report in **Data Output**. The former uses the created views to run similar reports to the latter. Use it if you need general info on the database or don't need the template for calling the check-in procedure.

Try this in the Query Tool before starting the website:

```sql
SELECT title, tickets_purchased, tickets_sold, attendance, cancellations
FROM event_stats
WHERE title = 'Harbor Lights Festival';
```

The demo returns **46 purchases, 44 tickets sold after cancellations, 38 check-ins, and 2 cancellations**.

## 2. Start the website on Windows

Install Python 3.10 or later if needed. Unzip the project and open the `stadium-ticket-manager` folder in VS Code. From the PowerShell terminal in that folder, run:

```powershell
py -m venv .venv
.\.venv\Scripts\python.exe -m pip install -r requirements.txt
Copy-Item .env.example .env
```

Open `.env` and fill in `PGPASSWORD` and the other settings for the connection you use in pgAdmin. Use the PostgreSQL role password. Keep `.env` on your computer. If your password contains spaces or a #, wrap it in quotes. Generate a persistent signing key with this command and paste the output into `SECRET_KEY`.

```powershell
.\.venv\Scripts\python.exe -c "import secrets; print(secrets.token_hex(32))"
```

Start the server and open [http://127.0.0.1:5000](http://127.0.0.1:5000).

```powershell
.\.venv\Scripts\python.exe app.py
```

On macOS or Linux, create the environment with `python3 -m venv .venv`, use `.venv/bin/python` for the Python commands, and copy the settings file with `cp .env.example .env`.

pgAdmin and Flask are two different clients connecting to the same PostgreSQL server. PostgreSQL must be running. You can close pgAdmin while using the site. This project runs locally, uses simulated payments and full refunds, and ties ticket access to the browser session. Use a made-up email such as `you@example.test` during the demo.

## 3. How the tables fit together

| Table | What one row represents | Keys and relationships |
| --- | --- | --- |
| `stadiums` | One venue, with an open/closed flag | PK `stadium_id` |
| `seats` | One physical seat at a venue | PK `seat_id`, FK `stadium_id` |
| `events` | One scheduled event at a venue | PK `event_id`, FK `stadium_id` |
| `pricing` | One seat offered at one event, at a listed price | PK `(event_id, seat_id)`, FKs to the event and the seat at the same stadium |
| `customers` | One customer record | PK `customer_id`, unique email |
| `tickets` | One purchase of an event seat | PK `ticket_id`, FK `customer_id`, composite FK to `pricing` |
| `cancellations` | One ticket cancellation and refund | PK and FK `ticket_id` |

The same physical seat can sell for $39 at one event and $44 at another. That is why the price lives in `pricing` and its key uses both IDs. When a seat sells, the ticket stores the amount actually paid. If the listed price changes later, the historical sale keeps its original amount.

## 4. Follow a purchase from the site to SQL

1. Open **Discover → Afterglow Live → View seats**. In `app.py`, the `event()` route reads `pricing` and `seats`. A seat is available when it has no ticket with `status = 'sold'` for that event.
2. Choose a seat and book it. The form sends the seat ID, name, and email to `book()`. Flask reads the price from PostgreSQL, finds or adds the customer, then creates the ticket. PostgreSQL's partial unique index blocks a second active ticket for the same event and seat, even if two shoppers submit at the same time.
3. In pgAdmin, run the query below. Match the ticket ID with **My tickets** on the site.
4. Cancel the booking in **My tickets** and rerun the query. `cancel()` changes the ticket status and inserts the refund in one transaction. The historical ticket stays in the database and the seat can sell again.

```sql
SELECT t.ticket_id, e.title, t.seat_id, t.status, t.price_paid, c.refund_amount
FROM tickets t
JOIN events e USING (event_id)
LEFT JOIN cancellations c USING (ticket_id)
ORDER BY t.ticket_id DESC
LIMIT 5;
```

## 5. Read a past-event report

Click **Past events**, then choose **Harbor Lights Festival**. The page reads `event_stats`, a view that combines seat inventory, ticket activity and refund totals. A view is a saved query. It uses the current data each time PostgreSQL runs it.

- **Tickets sold** counts tickets that remain active after cancellations.
- **Attendance** counts tickets with a recorded check-in. The sample data supplies historical check-ins. A stadium has an average only after it has a completed event.
- **Most popular events** are ranked by check-ins. **Popular price ranges** are ranked by active tickets sold for completed events using the price paid.
- **Net sales** equals gross sales minus recorded refunds. An event enters the archive after its scheduled end time.

During an event, staff can record a check-in in pgAdmin by replacing `123` with the relevant ticket ID. This permits check-in during the hour before the event starts through its scheduled end. The website includes a customer checkout and reporting interface, with check-in handled in pgAdmin.

```sql
UPDATE tickets t
SET checked_in_at = CURRENT_TIMESTAMP
FROM events e
WHERE t.event_id = e.event_id
  AND t.ticket_id = 123
  AND t.status = 'sold'
  AND t.checked_in_at IS NULL
  AND CURRENT_TIMESTAMP >= e.starts_at - interval '1 hour'
  AND CURRENT_TIMESTAMP < e.ends_at
RETURNING t.ticket_id, t.checked_in_at;
```
or

```sql
CALL check_in_ticket(145);

SELECT ticket_id, status, checked_in_at
FROM tickets
WHERE ticket_id = 145;
```
