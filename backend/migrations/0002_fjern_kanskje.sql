-- «Kanskje» er fjernet som svaralternativ: enten kommer man, eller så kommer man ikke.
-- Gjester som hadde svart «kanskje», regnes som at de ikke har svart, og må svare på nytt.
UPDATE guests SET rsvp = 'pending' WHERE rsvp = 'maybe';
