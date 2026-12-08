USE `Inventory`;

# Transactions (run as root)

# Sign out: Alice (level 1) signs out the Projector (level 1)
CALL SignOutItem(4, 1, 'Projector signed out by Alice');
SELECT ID, Name, IsAvailable FROM Items WHERE ID = 4;

# Sign out fails: Projector is already signed out, nothing is added
CALL SignOutItem(4, 2, 'Projector signed out by Bob');
SELECT * FROM ItemHistory WHERE Item_ID = 4 ORDER BY EntryID;

# Sign out fails: Alice does not have access level 3 for the Microscope
CALL SignOutItem(3, 1, 'Microscope signed out by Alice');
SELECT ID, Name, IsAvailable FROM Items WHERE ID = 3;

# Sign in: Projector is available again
CALL SignInItem(4);
SELECT ID, Name, IsAvailable FROM Items WHERE ID = 4;

# Move: location and history are updated together
CALL MoveItem(4, 302, 2);
SELECT ID, Name, Room_number, Building_ID FROM Items WHERE ID = 4;
SELECT * FROM ItemHistory WHERE Item_ID = 4 ORDER BY EntryID;

# Move fails: room does not exist, nothing changes
CALL MoveItem(4, 999, 2);
SELECT ID, Name, Room_number, Building_ID FROM Items WHERE ID = 4;

# Transfer fails: Alice (level 1) cannot own the Printer (level 2)
CALL TransferItem(2, 1);
SELECT ID, Name, Owner_id FROM Items WHERE ID = 2;

# Add Alice to Staff, now the transfer works
CALL AddOwnerToGroup(1, 2);
CALL TransferItem(2, 1);
SELECT ID, Name, Owner_id FROM Items WHERE ID = 2;

# Remove fails: Alice still needs Staff access for the Printer
CALL RemoveOwnerFromGroup(1, 2);
SELECT * FROM OwnerGroups WHERE Owner_ID = 1;

# Security

SHOW GRANTS FOR 'student_user'@'%';
SHOW GRANTS FOR 'employee_user'@'%';
SHOW GRANTS FOR 'admin_user'@'%';

# Log in as student_user (password student_pw):
# SELECT * FROM Level1Items;            -- works, only level 1 items
# CALL SignOutItem(4, 1, 'test');        -- works
# CALL SignInItem(4);                    -- works
# SELECT * FROM Items;                   -- denied
# DELETE FROM Items WHERE ID = 1;        -- denied
# CALL MoveItem(1, 250, 1);              -- denied

# Log in as employee_user (password employee_pw):
# SELECT * FROM Level2Items;            -- works, level 1 and 2 items
# CALL MoveItem(1, 250, 1);              -- works
# SELECT * FROM Items;                  -- denied, would show level 3 items and values
# UPDATE Items SET Item_Value = 0;       -- denied
# CALL AddOwnerToGroup(4, 3);            -- denied

# Log in as admin_user (password admin_pw):
# CALL AddOwnerToGroup(2, 3);            -- works
# CALL RemoveOwnerFromGroup(2, 3);       -- works

# Grant and revoke check (run as root)

# Take MoveItem away from employees
REVOKE EXECUTE ON PROCEDURE `Inventory`.`MoveItem` FROM 'employee_user'@'%';
SHOW GRANTS FOR 'employee_user'@'%';
# As employee_user: CALL MoveItem(1, 250, 1);  -- now denied

# Give it back
GRANT EXECUTE ON PROCEDURE `Inventory`.`MoveItem` TO 'employee_user'@'%';
SHOW GRANTS FOR 'employee_user'@'%';
# As employee_user: CALL MoveItem(1, 116, 1);  -- works again (back to room 116)

# Privileged view: employees see totals per building but not each item's value
SELECT * FROM InventoryByBuilding;
# As employee_user: SELECT * FROM InventoryByBuilding;  -- works
# As student_user:  SELECT * FROM InventoryByBuilding;  -- denied

# Grouped reporting

# Items and total value per building
SELECT * FROM InventoryByBuilding;

# Owners who have signed out more than one item
SELECT o.Name, COUNT(*) AS TimesSignedOut
FROM ItemHistory h
JOIN Owners o ON h.Owner_ID = o.ID
WHERE h.DateSignedOut IS NOT NULL
GROUP BY o.ID, o.Name
HAVING COUNT(*) > 1
ORDER BY TimesSignedOut DESC;

# Index before and after (B+-tree)

# After: type = ref, key = idx_items_building (index lookup)
EXPLAIN SELECT ID, Name, Item_Value FROM Items WHERE Building_ID = 3;

# Before: drop the index, type = ALL (full table scan)
ALTER TABLE Items DROP INDEX idx_items_building;
EXPLAIN SELECT ID, Name, Item_Value FROM Items WHERE Building_ID = 3;

# Put the index back
ALTER TABLE Items ADD INDEX idx_items_building (Building_ID);
EXPLAIN SELECT ID, Name, Item_Value FROM Items WHERE Building_ID = 3;

# Subquery vs join (equivalent logical plans)

# Items owned by members of the Staff group, written with a subquery
SELECT Name
FROM Items
WHERE Owner_id IN (
    SELECT Owner_ID FROM OwnerGroups WHERE Group_ID = 2
);

# Same query written with a join, same result
SELECT DISTINCT i.Name
FROM Items i
JOIN OwnerGroups og ON i.Owner_id = og.Owner_ID
WHERE og.Group_ID = 2;

# Compare the plans
EXPLAIN SELECT Name FROM Items WHERE Owner_id IN (SELECT Owner_ID FROM OwnerGroups WHERE Group_ID = 2);
EXPLAIN SELECT DISTINCT i.Name FROM Items i JOIN OwnerGroups og ON i.Owner_id = og.Owner_ID WHERE og.Group_ID = 2;

# Selection pushdown

# Filter applied after the join (in the outer query)
EXPLAIN
SELECT *
FROM (
    SELECT i.Name, b.Name AS Building, i.Building_ID
    FROM Items i
    JOIN Buildings b ON i.Building_ID = b.ID
) AS t
WHERE t.Building_ID = 3;

# Filter written next to the table it belongs to
EXPLAIN
SELECT i.Name, b.Name AS Building
FROM Items i
JOIN Buildings b ON i.Building_ID = b.ID
WHERE i.Building_ID = 3;
# Both plans use idx_items_building: MySQL pushes the selection down below the join

# Isolation (two terminals, both as root)
# Terminal 1: SET TRANSACTION ISOLATION LEVEL SERIALIZABLE; START TRANSACTION;
#             SELECT IsAvailable FROM Items WHERE ID = 4;
# Terminal 2: CALL SignOutItem(4, 4, 'test');   -- waits for terminal 1
# Terminal 1: COMMIT;                          -- terminal 2 now finishes

# Durability and log recovery
# 1 = the redo log is written to disk at every COMMIT, so committed changes survive a crash
SHOW VARIABLES LIKE 'innodb_flush_log_at_trx_commit';
# The failed calls earlier (e.g. MoveItem to room 999) are undone with the undo log by ROLLBACK
