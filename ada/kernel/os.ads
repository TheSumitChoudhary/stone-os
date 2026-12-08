with Stone_Types; use Stone_Types;
package OS is
   procedure Main (Profile, RAM : U64) with
      Export,
      Convention    => C,
      External_Name => "kmain",
      No_Return;
   function Dispatch (Op, Value : U64) return U64 with
      Export,
      Convention    => C,
      External_Name => "dispatch";
   procedure Fault with
      Export,
      Convention    => C,
      External_Name => "fault",
      No_Return;
   procedure Panic with
      Export,
      Convention    => C,
      External_Name => "stone_panic",
      No_Return;
end OS;
