-- fills demo values to tables. Can be run as a whole after the schema file. 
BEGIN;
INSERT INTO stadiums (name, city) VALUES
    ('Harbor Field', 'Bridgeport, CT'),
    ('Summit Arena', 'Hartford, CT'),
    ('Parkside Pavilion', 'New Haven, CT');

INSERT INTO seats (stadium_id, section, row_label, seat_number)
SELECT stadium_id, section.name, rows.label, numbers.num
FROM stadiums
CROSS JOIN (VALUES ('Field'), ('Lower'), ('Upper')) AS section(name)  --cross joins join all rows from all involved tables
CROSS JOIN (VALUES ('A'), ('B')) AS rows(label)
CROSS JOIN generate_series(1, 8) AS numbers(num)
ORDER BY stadium_id, section.name, rows.label, numbers.num;

INSERT INTO events (stadium_id, title, category, starts_at, ends_at, description)
SELECT s.stadium_id, d.title, d.category,
       CURRENT_TIMESTAMP + make_interval(days => d.day_offset),
       CURRENT_TIMESTAMP + make_interval(days => d.day_offset, hours => 3),
       d.description
FROM (VALUES --the numbers indicate the day offset relative to the CURRENT_TIMESTAMP value
    ('Harbor Field', 'Afterglow Live', 'Music', 7, 'An open-air night of indie rock and synth-pop on the waterfront.'),
    ('Summit Arena', 'Connecticut Derby', 'Sports', 12, 'Two local rivals meet under the lights for a full evening of soccer.'),
    ('Parkside Pavilion', 'The Late Set', 'Comedy', 22, 'A rotating lineup of stand-up comics comes to New Haven.'),
    ('Summit Arena', 'Baseline Classic', 'Sports', 35, 'A fast-paced basketball showcase featuring regional teams.'),
    ('Summit Arena', 'Overtime Invitational', 'Sports', -9, 'A regional tournament that went down to the final buzzer.'),
    ('Harbor Field', 'Harbor Lights Festival', 'Music', -20, 'A waterfront music festival with three local acts.'),
    ('Parkside Pavilion', 'Friday Night Laughs', 'Comedy', -42, 'An evening of stand-up and improv.'),
    ('Harbor Field', 'City Summer Cup', 'Sports', -72, 'A community soccer championship.')
) AS d(stadium, title, category, day_offset, description)
JOIN stadiums s ON s.name = d.stadium;

INSERT INTO pricing (event_id, seat_id, stadium_id, price)
SELECT e.event_id, s.seat_id, e.stadium_id,
       CASE s.section WHEN 'Field' THEN 119 WHEN 'Lower' THEN 74 ELSE 39 END
       + CASE WHEN e.category = 'Music' THEN 5 ELSE 0 END
FROM events e JOIN seats s USING (stadium_id);

INSERT INTO customers (name, email)
SELECT 'Demo Customer ' || n, 'demo' || n || '@example.test'
FROM generate_series(1, 48) AS n;

WITH demo_sales AS (
    SELECT p.*, e.title, e.starts_at, e.ends_at,
           ROW_NUMBER() OVER (PARTITION BY p.event_id ORDER BY s.seat_number, s.row_label, s.section) AS seat_rank --numbers seats separately per event
    FROM pricing p JOIN events e USING (event_id) JOIN seats s USING (seat_id)
)
INSERT INTO tickets (event_id, seat_id, customer_id, price_paid, purchased_at, status, checked_in_at)
SELECT event_id, seat_id, seat_rank::integer, price, starts_at - interval '3 days',
       CASE WHEN seat_rank IN (7, 18) THEN 'cancelled' ELSE 'sold' END,
       CASE WHEN seat_rank % 6 <> 0 AND seat_rank NOT IN (7, 18) THEN starts_at - interval '15 minutes' END
FROM demo_sales
WHERE ends_at <= CURRENT_TIMESTAMP
  AND seat_rank <= CASE title WHEN 'Harbor Lights Festival' THEN 46
                              WHEN 'Overtime Invitational' THEN 40
                              WHEN 'Friday Night Laughs' THEN 22 ELSE 34 END;

INSERT INTO cancellations (ticket_id, cancelled_at, refund_amount)
SELECT ticket_id, purchased_at + interval '1 day', price_paid
FROM tickets WHERE status = 'cancelled';
COMMIT;
