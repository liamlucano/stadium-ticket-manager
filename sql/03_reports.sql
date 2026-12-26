
-- Average checked-in attendance per stadium including completed events with zero check-ins. Onl
SELECT stadium, completed_events, average_attendance
FROM stadium_attendance ORDER BY average_attendance DESC, stadium;
SELECT * FROM event_stats;

-- Most popular completed events ranked by check-ins.
SELECT title, stadium, starts_at, attendance, tickets_sold, seats_offered, net_sales
FROM event_stats
WHERE ends_at <= CURRENT_TIMESTAMP
ORDER BY attendance DESC, starts_at DESC, event_id;

-- Most popular price ranges, ranked by active tickets sold for completed events.
SELECT price_range, tickets_sold
FROM price_range_popularity ORDER BY tickets_sold DESC, band;
