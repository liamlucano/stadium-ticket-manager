BEGIN;

CREATE TABLE stadiums (
    stadium_id integer GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    name text NOT NULL UNIQUE,
    city text NOT NULL,
    is_open boolean NOT NULL DEFAULT true
);

CREATE TABLE seats (
    seat_id integer GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    stadium_id integer NOT NULL REFERENCES stadiums,
    section text NOT NULL,
    row_label text NOT NULL,
    seat_number integer NOT NULL CHECK (seat_number > 0),
    UNIQUE (stadium_id, section, row_label, seat_number),
    UNIQUE (stadium_id, seat_id)
);

CREATE TABLE events (
    event_id integer GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    stadium_id integer NOT NULL REFERENCES stadiums,
    title text NOT NULL,
    category text NOT NULL CHECK (category IN ('Music', 'Sports', 'Comedy')),
    starts_at timestamptz NOT NULL,
    ends_at timestamptz NOT NULL CHECK (ends_at > starts_at),
    description text NOT NULL,
    UNIQUE (event_id, stadium_id)
);


CREATE TABLE customers (
    customer_id integer GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    name text NOT NULL,
    email text NOT NULL UNIQUE CHECK (email = lower(email))
);

-- Each row offers one seat for sale at one event.
-- The two foreign keys make sure the seat belongs to the event's stadium.
CREATE TABLE pricing (
    event_id integer NOT NULL,
    seat_id integer NOT NULL,
    stadium_id integer NOT NULL,
    price numeric(8,2) NOT NULL CHECK (price >= 0),
    PRIMARY KEY (event_id, seat_id),
    FOREIGN KEY (event_id, stadium_id) REFERENCES events (event_id, stadium_id),
    FOREIGN KEY (stadium_id, seat_id) REFERENCES seats (stadium_id, seat_id)
);

CREATE TABLE tickets (
    ticket_id integer GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    event_id integer NOT NULL,
    seat_id integer NOT NULL,
    customer_id integer NOT NULL REFERENCES customers,
    browser_id uuid, --tracks browser session
    price_paid numeric(8,2) NOT NULL CHECK (price_paid >= 0),
    purchased_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
    status text NOT NULL DEFAULT 'sold' CHECK (status IN ('sold', 'cancelled')),
    checked_in_at timestamptz CHECK (checked_in_at >= purchased_at),
    CHECK (status = 'sold' OR checked_in_at IS NULL),
    FOREIGN KEY (event_id, seat_id) REFERENCES pricing
);
SELECT * FROM tickets;
-- cancelled tickets stay in history. At most one sold ticket can occupy a seat.
CREATE UNIQUE INDEX tickets_one_active_per_seat
    ON tickets (event_id, seat_id) WHERE status = 'sold';

CREATE TABLE cancellations (
    ticket_id integer PRIMARY KEY REFERENCES tickets,
    cancelled_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
    refund_amount numeric(8,2) NOT NULL CHECK (refund_amount >= 0)
);

CREATE VIEW event_stats AS
WITH inventory AS (
    SELECT event_id, COUNT(*) AS seats_offered
    FROM pricing GROUP BY event_id
),
sales AS (
    SELECT t.event_id,
           COUNT(*) AS tickets_purchased,
           COUNT(*) FILTER (WHERE t.status = 'sold') AS tickets_sold,
           COUNT(t.checked_in_at) AS attendance,
           COUNT(c.ticket_id) AS cancellations,
           SUM(t.price_paid) AS gross_sales,
           SUM(c.refund_amount) AS total_refunds
    FROM tickets t
    LEFT JOIN cancellations c USING (ticket_id)
    GROUP BY t.event_id
)
SELECT e.event_id, e.title, e.stadium_id, s.name AS stadium, s.city, e.starts_at, e.ends_at,
       COALESCE(i.seats_offered, 0) AS seats_offered,
       COALESCE(a.tickets_purchased, 0) AS tickets_purchased,
       COALESCE(a.tickets_sold, 0) AS tickets_sold,
       COALESCE(a.attendance, 0) AS attendance,
       COALESCE(a.cancellations, 0) AS cancellations,
       COALESCE(a.gross_sales, 0) AS gross_sales,
       COALESCE(a.total_refunds, 0) AS total_refunds,
       COALESCE(a.gross_sales, 0) - COALESCE(a.total_refunds, 0) AS net_sales
FROM events e
JOIN stadiums s USING (stadium_id)
LEFT JOIN inventory i USING (event_id)
LEFT JOIN sales a USING (event_id);

CREATE VIEW stadium_attendance AS
SELECT stadium_id, stadium, COUNT(*) AS completed_events,
       ROUND(AVG(attendance), 1) AS average_attendance
FROM event_stats
WHERE ends_at <= CURRENT_TIMESTAMP
GROUP BY stadium_id, stadium;

CREATE VIEW price_range_popularity AS
WITH completed_sales AS (
    SELECT CASE WHEN t.price_paid < 50 THEN 1
                WHEN t.price_paid < 100 THEN 2 ELSE 3 END AS band
    FROM tickets t JOIN events e USING (event_id)
    WHERE e.ends_at <= CURRENT_TIMESTAMP AND t.status = 'sold'
)
SELECT bands.band, bands.price_range, COUNT(completed_sales.band) AS tickets_sold
FROM (VALUES (1, 'Under $50'), (2, '$50–$99.99'), (3, '$100 and up'))
     AS bands(band, price_range)
LEFT JOIN completed_sales USING (band)
GROUP BY bands.band, bands.price_range;

COMMIT;

-- creates the stored trigger that automates the refund process.
CREATE OR REPLACE FUNCTION record_ticket_refund()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
    INSERT INTO cancellations (ticket_id, refund_amount)
    VALUES (NEW.ticket_id, NEW.price_paid);

    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_record_ticket_refund
AFTER UPDATE OF status ON tickets
FOR EACH ROW
WHEN (OLD.status = 'sold' AND NEW.status = 'cancelled')
EXECUTE FUNCTION record_ticket_refund();

-- stored procedure for updating check-ins
CREATE OR REPLACE PROCEDURE check_in_ticket(p_ticket_id integer)
LANGUAGE plpgsql
AS $$
BEGIN
    UPDATE tickets AS t
    SET checked_in_at = CURRENT_TIMESTAMP
    FROM events AS e
    WHERE t.event_id = e.event_id
      AND t.ticket_id = p_ticket_id
      AND t.status = 'sold'
      AND t.checked_in_at IS NULL
      AND CURRENT_TIMESTAMP >= e.starts_at - INTERVAL '1 hour'
      AND CURRENT_TIMESTAMP < e.ends_at;

    IF NOT FOUND THEN
        RAISE EXCEPTION
            'Ticket % is missing or ineligible for check-in.', p_ticket_id;
    END IF;
END;
$$;