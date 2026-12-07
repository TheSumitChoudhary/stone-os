with Interfaces;
with System;
package Stone_Types with
     Pure is
   subtype U8 is Interfaces.Unsigned_8;
   subtype U16 is Interfaces.Unsigned_16;
   subtype U32 is Interfaces.Unsigned_32;
   subtype U64 is Interfaces.Unsigned_64;
   subtype Address is System.Address;
   type Bytes is array (Natural range <>) of U8 with
        Component_Size => 8;
   subtype Sector is Bytes (0 .. 511);
   subtype Key is Bytes (0 .. 31);
   subtype Note is Bytes (0 .. 135);
   subtype Manifest is Bytes (0 .. 199);
   subtype Signature is Bytes (0 .. 63);
   function Number (Data : Bytes; Offset, Size : Natural) return U64;
   procedure Put_Number (Data : in out Bytes; Offset, Size : Natural; Value : U64);
   function Matches (Data : Bytes; Offset : Natural; Text : String) return Boolean;
   procedure Put_Text (Data : in out Bytes; Offset : Natural; Text : String);
   function Decimal (N : U64) return String;
end Stone_Types;
