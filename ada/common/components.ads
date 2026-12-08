with Stone_Types; use Stone_Types;
package Components is
   Description_End : constant        := 72;
   Note_End        : constant        := 136;
   Approval_Offset : constant        := 208;
   Disk_Magic      : constant String := "STONEOS-MOTD-V1" & ASCII.NUL;
   function Valid_Disk_Header (Header : Sector) return Boolean;
   function Encode (Generation : U64; Text : String; Raw : out Sector) return Boolean;
   function Raw_Valid (Raw : Sector; Release_Key : Key) return Boolean;
   subtype Description is Bytes (0 .. 71);
   subtype Resource_Path is String (1 .. 71);
   function Describe (Raw : Sector) return Description;
   function Release_OK (N : Note; Release_Key : Key) return Boolean;
   function Offer_OK (M : Manifest; Release_Key, Test_Key : Key) return Boolean;
   function Join
     (Raw                   :     Sector;
      M                     :     Manifest;
      Release_Key, Test_Key :     Key;
      Bundle                : out Sector) return Boolean;
   function Installed (Bundle : Sector; Release_Key, Test_Key : Key) return Boolean;
   function Blob_Path (M : Manifest) return Resource_Path;
end Components;
