with Stone_Types; use Stone_Types;
package Board is
   function Ticks return U64 with
      Import,
      Convention    => C,
      External_Name => "stone_millis";
   procedure Barrier with
      Import,
      Convention    => C,
      External_Name => "stone_barrier";
   function Read32 (At_Addr : U64) return U32 with
      Import,
      Convention    => C,
      External_Name => "stone_read32";
   procedure Write32 (At_Addr : U64; Value : U32) with
      Import,
      Convention    => C,
      External_Name => "stone_write32";
   procedure Initialize (Profile, RAM : U64);
   function Phone_Port return Boolean;
   function Park_On_Halt return Boolean;
   function Console_Ready return Boolean;
   function Input return U64;
   procedure Console (Text : String);
   procedure Line (Text : String);
   procedure Num (N : U64; Base : Positive := 10);
   procedure Stop with
      No_Return;
   function Physical (A : Address) return U64;
end Board;
