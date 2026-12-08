with Stone_Types; use Stone_Types;
package Devices is
   procedure Initialize;
   function Read_Sector (Index : Natural; Data : out Sector) return Boolean;
   function Write_Sector (Index : Natural; Data : Sector) return Boolean;
   function Supports_Flush return Boolean;
   function Flush return Boolean;
   function Has_Disk return Boolean;
   function Has_Net return Boolean;
   subtype MAC_Address is Bytes (0 .. 5);
   function MAC return MAC_Address;
   function Receive (Data : out Bytes) return Natural;
   function Transmit (Data : Bytes) return Boolean;
end Devices;
