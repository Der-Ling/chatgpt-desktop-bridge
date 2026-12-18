// Only synthetic, in-memory nodes. No reference to user32 or UIAutomationClient.
using System;
using System.Collections.Generic;
using System.Linq;

namespace Fixture {
    public class ControlType {
        public string ProgrammaticName;
        ControlType(string name) { ProgrammaticName = "ControlType." + name; }
        public static readonly ControlType Button = new ControlType("Button"),
            Document = new ControlType("Document"), Text = new ControlType("Text"),
            StatusBar = new ControlType("StatusBar"), ListItem = new ControlType("ListItem");
    }
    public class Condition {
        public static readonly Condition TrueCondition = new Condition();
        public virtual bool Matches(AutomationElement el) { return true; }
    }
    public class PropertyCondition : Condition {
        string key;
        object value;
        public PropertyCondition(string k, object v) { key = k; value = v; }
        public override bool Matches(AutomationElement el) {
            if (key == "Name") return el.Name == (string)value;
            return key == "Type" && el.ControlType == (ControlType)value;
        }
    }
    public class AndCondition : Condition {
        Condition a, b;
        public AndCondition(Condition x, Condition y) { a = x; b = y; }
        public override bool Matches(AutomationElement el) { return a.Matches(el) && b.Matches(el); }
    }
    public enum TreeScope { Descendants }
    public class SelectionItemPattern {
        public const string IsSelectedProperty = "Selected";
    }
    public class ElementNotAvailableException : Exception {}
    public class TreeWalker {
        public static readonly TreeWalker ControlViewWalker = new TreeWalker();
        public AutomationElement GetParent(AutomationElement el) {
            if (AutomationElement.FailAt == "row" && AutomationElement.FailSearches > 0) {
                AutomationElement.FailSearches--;
                throw new ElementNotAvailableException();
            }
            return el.Parent;
        }
    }
    public class AutomationElement {
        public const string ControlTypeProperty = "Type", NameProperty = "Name";
        public static AutomationElement Window;
        public static int BindCount, Generation, FailBinds, FailSearches;
        public static string FailAt;
        public int ProcessId;
        public int Owner;
        private int generation;
        public static AutomationElement FromHandle(IntPtr h) {
            BindCount++;
            if (FailBinds > 0) { FailBinds--; throw new InvalidOperationException("fixture bind"); }
            return new AutomationElement { generation=Generation, ProcessId=Window.Owner };
        }
        private void CheckRoot(string at) {
            if (Generation != generation) throw new InvalidOperationException("stale fixture");
            if (FailAt == at && FailSearches > 0) {
                FailSearches--;
                throw new InvalidOperationException("fixture search");
            }
        }
        public static bool IsIconic(IntPtr h) { return Window.Minimized; }
        public bool Minimized;
        public object Selected;
        public object GetCurrentPropertyValue(string key, bool ignoreDefault) {
            if (key != SelectionItemPattern.IsSelectedProperty || !ignoreDefault) throw new ArgumentException();
            return Selected ?? new object();
        }
        public ControlType ControlType;
        public string Name;
        public bool IsEnabled;
        public AutomationElement Parent;
        public AutomationElement Current { get { return this; } }
        int id;
        public int[] GetRuntimeId() { return new int[]{7,id}; }
        List<AutomationElement> nodes = new List<AutomationElement>();
        public AutomationElement Add(ControlType type, string name, bool enabled, int rid, AutomationElement parent) {
            var el = new AutomationElement { ControlType=type, Name=name, IsEnabled=enabled, id=rid, Parent=parent };
            nodes.Add(el);
            return el;
        }
        public AutomationElement[] FindAll(TreeScope scope, Condition cond) {
            CheckRoot(cond.Matches(new AutomationElement{ControlType=ControlType.StatusBar}) ? "status" : "buttons");
            return Window.nodes.Where(cond.Matches).ToArray();
        }
        public AutomationElement FindFirst(TreeScope scope, Condition cond) {
            CheckRoot("first");
            return Window.nodes.FirstOrDefault(cond.Matches);
        }
    }
}
