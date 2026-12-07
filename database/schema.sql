CREATE DATABASE IF NOT EXISTS `Inventory`;

USE `Inventory`;

CREATE TABLE IF NOT EXISTS `AccessLevel`(
    `ID` INT NOT NULL, 
    `Name` VARCHAR(120) NOT NULL,
    `Rank` INT NOT NULL,
    PRIMARY KEY (`ID`),
    UNIQUE (`Rank`),

    CONSTRAINT CheckAccessRank
    CHECK (`Rank` >= 1)
);

CREATE TABLE IF NOT EXISTS `Group`(
    `ID` INT NOT NULL, 
    `Name` VARCHAR(120) NOT NULL,
    `Type` VARCHAR(120) NOT NULL,
    `AccessLevel_ID` INT NOT NULL,
    PRIMARY KEY (`ID`),
    FOREIGN KEY (`AccessLevel_ID`) REFERENCES `AccessLevel`(`ID`)
);

CREATE TABLE IF NOT EXISTS `Owners`(
    `ID` INT NOT NULL, 
    `Name` VARCHAR(120) NOT NULL,
    PRIMARY KEY (`ID`)
);

CREATE TABLE IF NOT EXISTS `Employee`(
    `ID` INT NOT NULL, 
    PRIMARY KEY (`ID`),
     FOREIGN KEY (`ID`) REFERENCES `Owners`(`ID`)
);

CREATE TABLE IF NOT EXISTS `Student`(
    `ID` INT NOT NULL, 
    PRIMARY KEY (`ID`),
     FOREIGN KEY (`ID`) REFERENCES `Owners`(`ID`)
);

CREATE TABLE IF NOT EXISTS `OwnerGroups`(
    `Owner_ID` INT NOT NULL,
    `Group_ID` INT NOT NULL,
    PRIMARY KEY (`Owner_ID`,`Group_ID`),
    FOREIGN KEY (`Owner_ID`) REFERENCES `Owners`(`ID`),
    FOREIGN KEY (`Group_ID`) REFERENCES `Group`(`ID`)
);

CREATE TABLE IF NOT EXISTS `Buildings`(
    `Name` VARCHAR(120) NOT NULL,
    `ID` INT NOT NULL,
    PRIMARY KEY (`ID`)
);

CREATE TABLE IF NOT EXISTS `Room`(
    `Building_ID` INT NOT NULL,
    `Number` INT NOT NULL,
    PRIMARY KEY (`Number`,`Building_ID`),
    FOREIGN KEY (`Building_ID`) REFERENCES `Buildings`(`ID`)
);

CREATE TABLE IF NOT EXISTS `Items`(
    `ID` INT NOT NULL ,
    `Name` VARCHAR(120) NOT NULL,
    `IsAvailable` BOOLEAN NOT NULL DEFAULT TRUE,
    `DateAcquired` DATE DEFAULT NULL,
    `Supplier` VARCHAR(120) DEFAULT NULL,
    `Owner_id` INT DEFAULT NULL,
    `Room_number` INT DEFAULT NULL,
    `Building_ID` INT DEFAULT NULL, 
    `RequiredAccessLevel` INT NOT NULL DEFAULT 1,
    `Item_Value` DECIMAL(10,2) DEFAULT NULL,
    PRIMARY KEY (`ID`),
    INDEX idx_items_building (`Building_ID`), # B+-tree index for lookups by building
    FOREIGN KEY (`Owner_ID`) REFERENCES `Owners`(`ID`),
    FOREIGN KEY (`Room_number`, `Building_ID`) REFERENCES `Room`(`Number`, `Building_ID`),
    FOREIGN KEY (`RequiredAccessLevel`) REFERENCES `AccessLevel`(`ID`),

    CONSTRAINT CheckItemValue
    CHECK (`Item_Value` >= 0),

    CONSTRAINT CheckItemRoomBuilding
    CHECK (
        (`Room_number` IS NULL AND `Building_ID` IS NULL)
        OR (`Room_number` IS NOT NULL AND `Building_ID` IS NOT NULL)
    )
);

CREATE TABLE IF NOT EXISTS `ItemHistory`(
    `EntryID` INT NOT NULL,
    `Item_ID` INT NOT NULL,
    `EntryDate` DATE NOT NULL,
    `Owner_ID` INT DEFAULT NULL,
    `Room_number` INT DEFAULT NULL,
    `Building_ID` INT DEFAULT NULL,
    `DateSignedIn` DATE DEFAULT NULL,
    `DateSignedOut` DATE DEFAULT NULL,
    `Notes` TEXT DEFAULT NULL,
    PRIMARY KEY (`Item_ID`, `EntryID`),
    FOREIGN KEY (`Item_ID`) REFERENCES `Items`(`ID`),
    FOREIGN KEY (`Owner_ID`) REFERENCES `Owners`(`ID`),
    FOREIGN KEY (`Room_number`, `Building_ID`) REFERENCES `Room`(`Number`, `Building_ID`),

    CONSTRAINT CheckHistoryDates
        CHECK (
            `DateSignedIn` IS NULL
            OR (
                `DateSignedOut` IS NOT NULL
                AND `DateSignedIn` >= `DateSignedOut`
            ) 
        ),

    CONSTRAINT CheckHistoryRoomBuilding
    CHECK (
        (`Room_number` IS NULL AND `Building_ID` IS NULL)
        OR (`Room_number` IS NOT NULL AND `Building_ID` IS NOT NULL)
    )
);

# Triggers

DELIMITER $
# Trigger: Check if owner has requried access level.
# Insert if yes, do nothing if no.
CREATE TRIGGER IF NOT EXISTS CheckItemAccessInsert
BEFORE INSERT ON Items
FOR EACH ROW
BEGIN
    IF NEW.Owner_ID IS NOT NULL AND (
        SELECT COALESCE(MAX(a.`Rank`), 0)
        FROM OwnerGroups og
        JOIN `Group` g ON og.Group_ID = g.ID
        JOIN AccessLevel a ON g.AccessLevel_ID = a.ID
        WHERE og.Owner_ID = NEW.Owner_ID
    ) 
    < 
    (
        SELECT `Rank`
        FROM AccessLevel
        WHERE ID = NEW.RequiredAccessLevel
    )
    THEN 
        SIGNAL SQLSTATE '45000' # reject insertion
            SET MESSAGE_TEXT = 'Owner does not have required access level for this item.';
    END IF;
END$

# Trigger: Check if owner has required access level on update.
CREATE TRIGGER IF NOT EXISTS CheckItemAccessUpdate
BEFORE UPDATE ON Items
FOR EACH ROW
BEGIN
    IF NEW.Owner_ID IS NOT NULL AND (
        SELECT COALESCE(MAX(a.`Rank`), 0)
        FROM OwnerGroups og
        JOIN `Group` g ON og.Group_ID = g.ID
        JOIN AccessLevel a ON g.AccessLevel_ID = a.ID
        WHERE og.Owner_ID = NEW.Owner_ID
    )
    <
    (
        SELECT `Rank`
        FROM AccessLevel
        WHERE ID = NEW.RequiredAccessLevel
    )
    THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Owner does not have required access level for this item.';
    END IF;
END$

# Trigger: Update ItemHistory when owner or location is changed

CREATE TRIGGER IF NOT EXISTS RecordItemHistory
AFTER UPDATE ON Items
FOR EACH ROW
BEGIN
    DECLARE new_entry INT;

    IF NOT (OLD.Owner_ID <=> NEW.Owner_ID)
       OR NOT (OLD.Room_number <=> NEW.Room_number)
       OR NOT (OLD.Building_ID <=> NEW.Building_ID)
    THEN
        SELECT COALESCE(MAX(EntryID), 0) + 1
        INTO new_entry
        FROM ItemHistory
        WHERE Item_ID = OLD.ID;

        INSERT INTO ItemHistory (
            EntryID,
            Item_ID,
            EntryDate,
            Owner_ID,
            Room_number,
            Building_ID,
            Notes
        )
        VALUES (
            new_entry,
            OLD.ID,
            CURRENT_DATE(),
            OLD.Owner_ID,
            OLD.Room_number,
            OLD.Building_ID,
            'Owner/location changed'
        );
    END IF;
END$

# Trigger: Check if changing group access level would remove an Owners required access level for any items they own.
CREATE TRIGGER IF NOT EXISTS CheckGroupAccessLevelChange
BEFORE UPDATE ON `Group`
FOR EACH ROW
BEGIN
    IF EXISTS (
            SELECT 1
            FROM OwnerGroups og
            JOIN Items i ON og.Owner_ID = i.Owner_ID
            WHERE og.Group_ID = OLD.ID
            AND (
                SELECT COALESCE(MAX(a.`Rank`), 0)
                FROM OwnerGroups og2
                JOIN `Group` g ON og2.Group_ID = g.ID
                JOIN AccessLevel a ON 
                    a.ID = CASE
                        WHEN og2.Group_ID = OLD.ID THEN NEW.AccessLevel_ID
                        ELSE g.AccessLevel_ID
                    END
                WHERE og2.Owner_ID = og.Owner_ID
            )
            < 
            (
                SELECT `Rank`
                FROM AccessLevel
                WHERE ID = i.RequiredAccessLevel
            )
    )
    THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Changing this group''s access level would remove an owner''s required access level for an item they own.';
    END IF;
END$

# Trigger: Prevent removing an owner from a group if their remaining access level would be below the requirement of any item they own.
CREATE TRIGGER IF NOT EXISTS CheckOwnerGroupRemoval
BEFORE DELETE ON OwnerGroups
FOR EACH ROW
BEGIN
    IF (
        # Highest rank from the owners OTHER groups
        SELECT COALESCE(MAX(a.`Rank`), 0)
        FROM OwnerGroups og
        JOIN `Group` g ON og.Group_ID = g.ID
        JOIN AccessLevel a ON g.AccessLevel_ID = a.ID
        WHERE og.Owner_ID = OLD.Owner_ID
          AND og.Group_ID <> OLD.Group_ID
    )
    <
    (
        # Highest rank required by any item the owner holds
        SELECT COALESCE(MAX(a.`Rank`), 0)
        FROM Items i
        JOIN AccessLevel a ON i.RequiredAccessLevel = a.ID
        WHERE i.Owner_ID = OLD.Owner_ID
    )
    THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Removing owner from this group would mean they own an item that requires a higher access level than they would have left.';
    END IF;
END$

# Trigger: Set item availability when an ItemHistory is inserted

CREATE TRIGGER IF NOT EXISTS UpdateItemAvailabileOnInsert
AFTER INSERT ON ItemHistory
FOR EACH ROW
BEGIN
    IF NEW.DateSignedOut IS NOT NULL
       OR NEW.DateSignedIn IS NOT NULL THEN

        UPDATE Items
        SET IsAvailable = NOT EXISTS (
            SELECT 1
            FROM ItemHistory
            WHERE Item_id = NEW.Item_id
              AND DateSignedOut IS NOT NULL
              AND DateSignedIn IS NULL
        )
        WHERE ID = NEW.Item_id;

    END IF;
END$

# Trigger: Calculate availability again whenever any ItemHistory entry is updated

CREATE TRIGGER IF NOT EXISTS UpdateItemAvailableOnUpdate
AFTER UPDATE ON ItemHistory
FOR EACH ROW
BEGIN
    IF NOT (OLD.DateSignedOut <=> NEW.DateSignedOut)
       OR NOT (OLD.DateSignedIn <=> NEW.DateSignedIn) THEN

        UPDATE Items
        SET IsAvailable = NOT EXISTS (
            SELECT 1
            FROM ItemHistory
            WHERE Item_id = NEW.Item_id
              AND DateSignedOut IS NOT NULL
              AND DateSignedIn IS NULL
        )
        WHERE ID = NEW.Item_id;

    END IF;
END$

DELIMITER ;


# Transactions

DELIMITER $
# Sign out an item to an owner.
# Serializable so two people cannot sign out the same item at the same time.
CREATE PROCEDURE IF NOT EXISTS SignOutItem(
    IN p_item_id INT,
    IN p_owner_id INT,
    IN p_notes TEXT
)
BEGIN
    # Undo the whole transaction if any statement fails
    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        RESIGNAL;
    END;

    SET TRANSACTION ISOLATION LEVEL SERIALIZABLE;
    START TRANSACTION;

    SET @available = NULL;
    SELECT IsAvailable INTO @available
    FROM Items
    WHERE ID = p_item_id;

    IF @available IS NULL OR @available = FALSE THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Item does not exist or is already signed out.';
    END IF;

    # Owner must have the required access level for the item
    IF (
        SELECT COALESCE(MAX(a.`Rank`), 0)
        FROM OwnerGroups og
        JOIN `Group` g ON og.Group_ID = g.ID
        JOIN AccessLevel a ON g.AccessLevel_ID = a.ID
        WHERE og.Owner_ID = p_owner_id
    )
    <
    (
        SELECT a.`Rank`
        FROM Items i
        JOIN AccessLevel a ON i.RequiredAccessLevel = a.ID
        WHERE i.ID = p_item_id
    )
    THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Owner does not have required access level for this item.';
    END IF;

    SELECT COALESCE(MAX(EntryID), 0) + 1 INTO @entry
    FROM ItemHistory
    WHERE Item_ID = p_item_id;

    # UpdateItemAvailabileOnInsert trigger sets IsAvailable to FALSE
    INSERT INTO ItemHistory (EntryID, Item_ID, EntryDate, Owner_ID, Room_number, Building_ID, DateSignedOut, Notes)
    SELECT @entry, ID, CURRENT_DATE(), p_owner_id, Room_number, Building_ID, CURRENT_DATE(), p_notes
    FROM Items
    WHERE ID = p_item_id;

    COMMIT;
END$

# Sign an item back in.
CREATE PROCEDURE IF NOT EXISTS SignInItem(
    IN p_item_id INT
)
BEGIN
    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        RESIGNAL;
    END;

    START TRANSACTION;

    # UpdateItemAvailableOnUpdate trigger sets IsAvailable back to TRUE
    UPDATE ItemHistory
    SET DateSignedIn = CURRENT_DATE()
    WHERE Item_ID = p_item_id
      AND DateSignedOut IS NOT NULL
      AND DateSignedIn IS NULL;

    SELECT ROW_COUNT() INTO @numAffected;

    IF @numAffected = 1 THEN
        COMMIT;
    ELSE
        ROLLBACK;
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Item is not signed out.';
    END IF;
END$

# Move an item to a new room.
# The location change and the ItemHistory entry from RecordItemHistory are saved together.
CREATE PROCEDURE IF NOT EXISTS MoveItem(
    IN p_item_id INT,
    IN p_room_number INT,
    IN p_building_id INT
)
BEGIN
    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        RESIGNAL;
    END;

    START TRANSACTION;

    UPDATE Items
    SET Room_number = p_room_number,
        Building_ID = p_building_id
    WHERE ID = p_item_id;

    SELECT ROW_COUNT() INTO @numAffected;

    IF @numAffected = 1 THEN
        COMMIT;
    ELSE
        ROLLBACK;
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Item does not exist or is already in that room.';
    END IF;
END$

# Give an item a new owner.
# CheckItemAccessUpdate checks access, RecordItemHistory adds the history entry.
CREATE PROCEDURE IF NOT EXISTS TransferItem(
    IN p_item_id INT,
    IN p_owner_id INT
)
BEGIN
    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        RESIGNAL;
    END;

    START TRANSACTION;

    UPDATE Items
    SET Owner_ID = p_owner_id
    WHERE ID = p_item_id;

    SELECT ROW_COUNT() INTO @numAffected;

    IF @numAffected = 1 THEN
        COMMIT;
    ELSE
        ROLLBACK;
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Item does not exist or already has that owner.';
    END IF;
END$

# Add an owner to a group so they get that group's access level.
CREATE PROCEDURE IF NOT EXISTS AddOwnerToGroup(
    IN p_owner_id INT,
    IN p_group_id INT
)
BEGIN
    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        RESIGNAL;
    END;

    START TRANSACTION;

    INSERT INTO OwnerGroups (Owner_ID, Group_ID)
    VALUES (p_owner_id, p_group_id);

    COMMIT;
END$

# Remove an owner from a group.
# CheckOwnerGroupRemoval blocks it if they still need the access level.
CREATE PROCEDURE IF NOT EXISTS RemoveOwnerFromGroup(
    IN p_owner_id INT,
    IN p_group_id INT
)
BEGIN
    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        RESIGNAL;
    END;

    START TRANSACTION;

    DELETE FROM OwnerGroups
    WHERE Owner_ID = p_owner_id
      AND Group_ID = p_group_id;

    SELECT ROW_COUNT() INTO @numAffected;

    IF @numAffected = 1 THEN
        COMMIT;
    ELSE
        ROLLBACK;
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Owner is not in that group.';
    END IF;
END$

DELIMITER ;

# Security

# Items that need access level 1, without value or supplier
CREATE OR REPLACE VIEW `Level1Items` AS
SELECT i.ID, i.Name, i.IsAvailable, i.Room_number, i.Building_ID
FROM Items i
JOIN AccessLevel a ON i.RequiredAccessLevel = a.ID
WHERE a.`Rank` <= 1;

# Items that need access level 2 or lower, without value or supplier
CREATE OR REPLACE VIEW `Level2Items` AS
SELECT i.ID, i.Name, i.IsAvailable, i.Room_number, i.Building_ID
FROM Items i
JOIN AccessLevel a ON i.RequiredAccessLevel = a.ID
WHERE a.`Rank` <= 2;

# Report: number of items and total value in each building (grouped, no per-item values)
CREATE OR REPLACE VIEW `InventoryByBuilding` AS
SELECT b.Name AS Building, COUNT(i.ID) AS NumItems, COALESCE(SUM(i.Item_Value), 0) AS TotalValue
FROM Buildings b
LEFT JOIN Items i ON i.Building_ID = b.ID
GROUP BY b.ID, b.Name;

# One user for each type of group
CREATE USER IF NOT EXISTS 'student_user'@'%' IDENTIFIED BY 'student_pw';
CREATE USER IF NOT EXISTS 'employee_user'@'%' IDENTIFIED BY 'employee_pw';
CREATE USER IF NOT EXISTS 'admin_user'@'%' IDENTIFIED BY 'admin_pw';

# Students can only see level 1 items and sign items in/out
GRANT SELECT ON `Inventory`.`Level1Items` TO 'student_user'@'%';
GRANT EXECUTE ON PROCEDURE `Inventory`.`SignOutItem` TO 'student_user'@'%';
GRANT EXECUTE ON PROCEDURE `Inventory`.`SignInItem` TO 'student_user'@'%';

# Employees can see level 2 items, read inventory, and move/transfer items
GRANT SELECT ON `Inventory`.`Level2Items` TO 'employee_user'@'%';
GRANT SELECT ON `Inventory`.`Items` TO 'employee_user'@'%';
GRANT SELECT ON `Inventory`.`ItemHistory` TO 'employee_user'@'%';
GRANT EXECUTE ON PROCEDURE `Inventory`.`SignOutItem` TO 'employee_user'@'%';
GRANT EXECUTE ON PROCEDURE `Inventory`.`SignInItem` TO 'employee_user'@'%';
GRANT EXECUTE ON PROCEDURE `Inventory`.`MoveItem` TO 'employee_user'@'%';
GRANT EXECUTE ON PROCEDURE `Inventory`.`TransferItem` TO 'employee_user'@'%';
GRANT SELECT ON `Inventory`.`InventoryByBuilding` TO 'employee_user'@'%';

# Admins have full access, only they can change groups or delete records
GRANT ALL PRIVILEGES ON `Inventory`.* TO 'admin_user'@'%';
