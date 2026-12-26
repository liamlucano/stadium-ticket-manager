-- Average checked-in attendance per stadium including completed events with zero check-ins.
SELECT
    s.name AS stadium,
    COUNT(es.event_id) AS completed_events,
    ROUND(AVG(es.attendance), 1) AS average_attendance
FROM stadiums AS s
JOIN event_stats AS es ON es.stadium_id = s.stadium_id
WHERE es.ends_at <= CURRENT_TIMESTAMP
GROUP BY s.stadium_id, s.name
ORDER BY average_attendance DESC, stadium;

-- Most popular completed events ranked by check-ins.
SELECT
    e.title,
    e.starts_at,
    COUNT(t.checked_in_at) AS attendance
FROM events AS e
LEFT JOIN tickets AS t ON t.event_id = e.event_id
WHERE e.ends_at <= CURRENT_TIMESTAMP
GROUP BY e.event_id, e.title, e.starts_at
ORDER BY attendance DESC, e.starts_at DESC, e.event_id;

-- Most popular price ranges, ranked by active tickets sold for completed events.
WITH completed_sales AS (
    SELECT
        CASE
            WHEN t.price_paid < 50 THEN 1
            WHEN t.price_paid < 100 THEN 2
            ELSE 3
        END AS band
    FROM tickets AS t
    JOIN events AS e ON e.event_id = t.event_id
    WHERE e.ends_at <= CURRENT_TIMESTAMP
      AND t.status = 'sold'
)
SELECT
    b.price_range,
    COUNT(cs.band) AS tickets_sold
FROM (VALUES
    (1, 'Under $50'),
    (2, '$50–$99.99'),
    (3, '$100 and up')
) AS b(band, price_range)
LEFT JOIN completed_sales AS cs ON cs.band = b.band
GROUP BY b.band, b.price_range
ORDER BY tickets_sold DESC, b.band;

-- Verify the stored procedure works
BEGIN;

UPDATE events
SET starts_at = CURRENT_TIMESTAMP + INTERVAL '30 minutes',
    ends_at   = CURRENT_TIMESTAMP + INTERVAL '3 hours 30 minutes'
WHERE event_id = (
    SELECT event_id
    FROM tickets
    WHERE ticket_id = 145
);

CALL check_in_ticket(145);

SELECT ticket_id, status, checked_in_at
FROM tickets
WHERE ticket_id = 145;

SELECT * FROM tickets;