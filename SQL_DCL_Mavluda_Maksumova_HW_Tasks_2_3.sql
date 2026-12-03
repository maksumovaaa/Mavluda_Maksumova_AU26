-- SQL DCL HW - Tasks 2 and 3
-- Mavluda Maksumova
-- Run as the postgres superuser in the dvdrental database.
-- I use SET ROLE to act as another user, and RESET ROLE to come back.

--====================================================
-- TASK 2
--====================================================

-- 2.0 Clean start (so the script can be run again; roles may already exist)
DO $$
DECLARE r text;
BEGIN
  FOREACH r IN ARRAY ARRAY['client_mary_smith','rentaluser','rental'] LOOP
    IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = r) THEN
      EXECUTE format('DROP OWNED BY %I', r);
      EXECUTE format('DROP ROLE %I', r);
    END IF;
  END LOOP;
END $$;
-- Note: if RLS was enabled by a previous run, this also removes the policies.

-- 2.1 Create user "rentaluser", can only connect
CREATE ROLE rentaluser LOGIN PASSWORD 'rentalpassword';
GRANT CONNECT ON DATABASE dvdrental TO rentaluser;

-- Check: the user cannot read anything yet
SET ROLE rentaluser;
SELECT * FROM customer;
-- ERROR: permission denied for table customer
RESET ROLE;

-- 2.2 Allow reading the "customer" table
GRANT USAGE ON SCHEMA public TO rentaluser;   -- needed to see tables in the schema
GRANT SELECT ON customer TO rentaluser;

-- Success:
SET ROLE rentaluser;
SELECT * FROM customer;
-- Denied (no rights on payment):
SELECT * FROM payment;
-- ERROR: permission denied for table payment
RESET ROLE;

-- 2.3 Create group "rental" and add rentaluser
CREATE ROLE rental;                -- no LOGIN, so it is a group
GRANT rental TO rentaluser;

-- 2.4 Give the group INSERT and UPDATE on "rental" table
GRANT INSERT, UPDATE ON rental TO rental;
-- UPDATE with WHERE also needs SELECT, and INSERT needs the id sequence:
GRANT SELECT ON rental TO rental;
GRANT USAGE, SELECT ON SEQUENCE rental_rental_id_seq TO rental;

-- Success: insert one row and update one row
SET ROLE rentaluser;

INSERT INTO rental (rental_date, inventory_id, customer_id, return_date, staff_id)
VALUES (now(), 1, 1, NULL, 1);

UPDATE rental
SET return_date = now()
WHERE rental_id = 1;

SELECT rental_id, rental_date, customer_id, return_date
FROM rental
ORDER BY rental_id DESC
LIMIT 3;
RESET ROLE;

-- 2.5 Take away INSERT from the group
REVOKE INSERT ON rental FROM rental;

-- Denied:
SET ROLE rentaluser;
INSERT INTO rental (rental_date, inventory_id, customer_id, return_date, staff_id)
VALUES (now(), 2, 1, NULL, 1);
-- ERROR: permission denied for table rental

-- UPDATE still works (only INSERT was revoked):
UPDATE rental SET return_date = now() WHERE rental_id = 1;
RESET ROLE;

-- 2.6 Personal role for an existing customer
-- First find a customer who has both rentals and payments:
SELECT c.customer_id, c.first_name, c.last_name,
       (SELECT count(*) FROM rental  r WHERE r.customer_id = c.customer_id) AS rentals,
       (SELECT count(*) FROM payment p WHERE p.customer_id = c.customer_id) AS payments
FROM customer c
WHERE c.customer_id = 1;
-- MARY SMITH (customer_id = 1) has many rentals and payments.

CREATE ROLE client_mary_smith LOGIN PASSWORD 'marypass';
GRANT CONNECT ON DATABASE dvdrental TO client_mary_smith;
GRANT USAGE ON SCHEMA public TO client_mary_smith;
GRANT SELECT ON rental, payment TO client_mary_smith;

-- Success:
SET ROLE client_mary_smith;
SELECT count(*) FROM rental;       -- works now (all rows, RLS is not on yet)
-- Denied:
SELECT * FROM staff;
-- ERROR: permission denied for table staff
INSERT INTO rental (rental_date, inventory_id, customer_id, staff_id)
VALUES (now(), 3, 1, 1);
-- ERROR: permission denied for table rental
RESET ROLE;

--====================================================
-- TASK 3 - Row-level security
--====================================================

-- Turn RLS on (payment is a partitioned table; the policy on the
-- parent table works when we query the parent)
ALTER TABLE rental  ENABLE ROW LEVEL SECURITY;
ALTER TABLE payment ENABLE ROW LEVEL SECURITY;

-- Mary sees only rows where customer_id = 1
CREATE POLICY mary_rental_policy ON rental
    FOR SELECT TO client_mary_smith
    USING (customer_id = 1);

CREATE POLICY mary_payment_policy ON payment
    FOR SELECT TO client_mary_smith
    USING (customer_id = 1);

-- Check policies
SELECT tablename, policyname, roles, cmd, qual FROM pg_policies;

-- Allowed records: only her own data
SET ROLE client_mary_smith;
SELECT * FROM rental;                              -- all rows have customer_id = 1
SELECT * FROM payment;                             -- all rows have customer_id = 1
SELECT count(*), min(customer_id), max(customer_id) FROM rental;   -- 1 | 1
SELECT count(*), min(customer_id), max(customer_id) FROM payment;  -- 1 | 1

-- Denied: other customers' records -> 0 rows
SELECT * FROM rental  WHERE customer_id = 2;       -- 0 rows
SELECT * FROM payment WHERE customer_id = 2;       -- 0 rows

-- Denied: trying to change data -> error
UPDATE rental SET return_date = now() WHERE rental_id = 1;
-- ERROR: permission denied for table rental
RESET ROLE;

-- Note: the owner/superuser (postgres) ignores RLS, so it still sees all rows.
-- Note: rentaluser has no policy now, so with RLS on it sees 0 rows in rental
-- (RLS is "deny by default").
SET ROLE rentaluser;
SELECT count(*) FROM rental;     -- 0
RESET ROLE;
