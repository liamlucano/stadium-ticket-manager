import os
import re
import secrets
from uuid import uuid4

import psycopg
from dotenv import load_dotenv
from flask import Flask, abort, flash, redirect, render_template, request, session, url_for
from psycopg.errors import UniqueViolation
from psycopg.rows import dict_row

load_dotenv()
app = Flask(__name__)
app.secret_key = os.getenv("SECRET_KEY") or secrets.token_hex(32)
app.config.update(SESSION_COOKIE_SAMESITE="Lax", MAX_CONTENT_LENGTH=16_384)


def connect():
    # libpq reads the PG* settings in .env.
    return psycopg.connect(row_factory=dict_row, options="-c timezone=America/New_York")


@app.template_filter()
def event_date(value):
    return value.strftime("%a, %b %d · %I:%M %p %Z")


@app.template_filter()
def money(value):
    return f"${value:,.2f}"


@app.context_processor
def form_token():
    if "csrf" not in session:
        session["csrf"] = secrets.token_urlsafe(24)
    return {"csrf": session["csrf"]}


@app.before_request
def verify_form():
    if request.method == "POST":
        expected = session.get("csrf")
        if not expected or not secrets.compare_digest(
            expected.encode(), request.form.get("csrf", "").encode()
        ):
            abort(400, "This form expired. Reload the page and try again.")


EVENT_LIST = """
    SELECT e.*, s.name AS stadium, s.city,
           stats.seats_offered - stats.tickets_sold AS available,
           (SELECT MIN(p.price) FROM pricing p
            WHERE p.event_id = e.event_id AND NOT EXISTS (
                SELECT 1 FROM tickets t WHERE t.event_id = p.event_id
                AND t.seat_id = p.seat_id AND t.status = 'sold'
            )) AS from_price
    FROM events e JOIN stadiums s USING (stadium_id)
    JOIN event_stats stats USING (event_id)
    WHERE e.starts_at > CURRENT_TIMESTAMP AND s.is_open
"""


@app.get("/")
def index():
    search = request.args.get("q", "").strip()[:100]
    category = request.args.get("category", "")
    if category not in ("Music", "Sports", "Comedy"):
        category = ""
    with connect() as db:
        events = db.execute(
            EVENT_LIST + """
            AND (%s = '' OR e.category = %s)
            AND (strpos(lower(e.title || ' ' || s.name || ' ' || s.city), lower(%s)) > 0)
            ORDER BY e.starts_at, e.event_id
            """,
            (category, category, search),
        ).fetchall()
    return render_template("index.html", events=events, search=search, category=category)


@app.get("/events/<int:event_id>")
def event(event_id):
    with connect() as db:
        detail = db.execute("""
            SELECT e.*, s.name AS stadium, s.city,
                   e.starts_at > CURRENT_TIMESTAMP AND s.is_open AS bookable,
                   e.ends_at <= CURRENT_TIMESTAMP AS completed
            FROM events e JOIN stadiums s USING (stadium_id)
            WHERE e.event_id = %s
        """, (event_id,)).fetchone()
        if detail is None:
            abort(404)
        if detail["completed"]:
            return redirect(url_for("history", selected=event_id))
        seats = db.execute("""
            SELECT p.seat_id, s.section, s.row_label, s.seat_number, p.price,
                   NOT EXISTS (
                       SELECT 1 FROM tickets t WHERE t.event_id = p.event_id
                       AND t.seat_id = p.seat_id AND t.status = 'sold'
                   ) AS available
            FROM pricing p JOIN seats s USING (seat_id)
            WHERE p.event_id = %s
            ORDER BY p.price DESC, s.section, s.row_label, s.seat_number
        """, (event_id,)).fetchall()
    return render_template("event.html", event=detail, seats=seats)


@app.post("/events/<int:event_id>/book")
def book(event_id):
    name = request.form.get("name", "").strip()
    email = request.form.get("email", "").strip().lower()
    seat_id = request.form.get("seat_id", type=int)
    if not 1 <= len(name) <= 100 or len(email) > 254 or not re.fullmatch(r"[^@\s]+@[^@\s]+\.[^@\s]+", email) or seat_id is None:
        flash("Choose a seat and enter a valid name and email.")
        return redirect(url_for("event", event_id=event_id), code=303)

    browser_id = session.setdefault("browser_id", str(uuid4()))
    try:
        with connect() as db:
            price = db.execute("""
                SELECT p.price FROM pricing p
                JOIN events e USING (event_id, stadium_id)
                JOIN stadiums s USING (stadium_id)
                WHERE p.event_id = %s AND p.seat_id = %s
                AND e.starts_at > CURRENT_TIMESTAMP AND s.is_open
                FOR SHARE OF e, s, p
            """, (event_id, seat_id)).fetchone()
            if price is None:
                flash("This seat is unavailable for booking.")
                return redirect(url_for("event", event_id=event_id), code=303)
            db.execute("""
                INSERT INTO customers (name, email) VALUES (%s, %s)
                ON CONFLICT (email) DO NOTHING
            """, (name, email))
            # The partial unique index is the final guard against a double booking.
            db.execute("""
                INSERT INTO tickets (event_id, seat_id, customer_id, price_paid, browser_id)
                SELECT %s, %s, customer_id, %s, %s FROM customers WHERE email = %s
            """, (event_id, seat_id, price["price"], browser_id, email))
    except UniqueViolation as error:
        if error.diag.constraint_name != "tickets_one_active_per_seat":
            raise
        flash("That seat has already sold. Pick another seat.")
        return redirect(url_for("event", event_id=event_id), code=303)
    flash("Your demo ticket is booked.")
    return redirect(url_for("my_tickets"), code=303)


@app.get("/my-tickets")
def my_tickets():
    with connect() as db:
        tickets = db.execute("""
            SELECT t.ticket_id, t.status, t.price_paid, t.purchased_at,
                   e.title, e.starts_at, s.section, s.row_label, s.seat_number,
                   t.status = 'sold' AND t.checked_in_at IS NULL
                       AND e.starts_at > CURRENT_TIMESTAMP AS can_cancel,
                   c.refund_amount
            FROM tickets t
            JOIN events e USING (event_id)
            JOIN seats s USING (seat_id)
            LEFT JOIN cancellations c USING (ticket_id)
            WHERE t.browser_id = %s
            ORDER BY t.purchased_at DESC, t.ticket_id DESC
        """, (session.get("browser_id"),)).fetchall()
    return render_template("tickets.html", tickets=tickets)


@app.post("/my-tickets/<int:ticket_id>/cancel")
def cancel(ticket_id):
    with connect() as db:
        ticket = db.execute("""
            UPDATE tickets t SET status = 'cancelled'
            FROM events e
            WHERE t.ticket_id = %s AND t.browser_id = %s AND t.event_id = e.event_id
              AND t.status = 'sold' AND t.checked_in_at IS NULL
              AND e.starts_at > CURRENT_TIMESTAMP
            RETURNING t.price_paid
        """, (ticket_id, session.get("browser_id"))).fetchone()
        if ticket is None:
            abort(404)
    flash("Ticket cancelled. A demo refund was recorded and the seat is available again.")
    return redirect(url_for("my_tickets"), code=303)


@app.get("/history")
def history():
    selected = request.args.get("selected", type=int)
    with connect() as db:
        events = db.execute("""
            SELECT * FROM event_stats
            WHERE ends_at <= CURRENT_TIMESTAMP
            ORDER BY starts_at DESC, event_id
        """).fetchall()
        detail = next((event for event in events if event["event_id"] == selected), None)
        if selected is not None and detail is None:
            abort(404)
        stadiums = db.execute("""
            SELECT * FROM stadium_attendance ORDER BY average_attendance DESC, stadium
        """).fetchall()
        popular = db.execute("""
            SELECT title, attendance FROM event_stats WHERE ends_at <= CURRENT_TIMESTAMP
            ORDER BY attendance DESC, starts_at DESC, event_id LIMIT 5
        """).fetchall()
        prices = db.execute("""
            SELECT * FROM price_range_popularity ORDER BY tickets_sold DESC, band
        """).fetchall()
    return render_template("history.html", events=events, detail=detail,
                           stadiums=stadiums, popular=popular, prices=prices)


@app.errorhandler(psycopg.OperationalError)
def database_unavailable(error):
    app.logger.error("Database connection failed: %s", error)
    return render_template("unavailable.html"), 503


if __name__ == "__main__":
    app.run(host="127.0.0.1", port=5000)
