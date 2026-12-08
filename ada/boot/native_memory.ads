with Interfaces; use Interfaces;
package Native_Memory with
     Pure is
   type Table is array (0 .. 511) of Unsigned_64;
   type Tables is array (0 .. 4) of Table;
   --  Return the temporary identity entry to remove (one-based), 0 for none,
   --  or Unsigned_64'Last if the handoff placement is unsupported.
   function Prepare
     (T                             : access Tables;
      Physical_Tables, RAM, Profile : Unsigned_64) return Unsigned_64 with
      Export,
      Convention    => C,
      External_Name => "stone_native_tables";
end Native_Memory;
