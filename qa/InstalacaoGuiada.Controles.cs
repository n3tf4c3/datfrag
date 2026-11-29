using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading.Tasks;
using System.Windows.Automation;

// Operate the same accessibility controls exposed to a user outside the app process.
public static class ControlesGuiados
{
    private delegate bool Visit(IntPtr h, IntPtr unused);
    [DllImport("user32.dll")] private static extern bool EnumWindows(Visit visit, IntPtr data);
    [DllImport("user32.dll")] private static extern bool EnumChildWindows(IntPtr parent, Visit visit, IntPtr data);
    [DllImport("user32.dll")] private static extern int GetDlgCtrlID(IntPtr h);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern int GetClassName(IntPtr h, StringBuilder name, int size);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern IntPtr SendMessageTimeout(IntPtr h, uint msg, UIntPtr wp, string text, uint flags, uint timeout, out IntPtr result);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern int GetWindowText(IntPtr h, StringBuilder title, int size);
    [DllImport("user32.dll")] private static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
    [DllImport("user32.dll")] private static extern bool IsWindowVisible(IntPtr h);

    public static string[] JanelasNativas()
    {
        var dados = new List<string>();
        EnumWindows((h, unused) => {
            var nome = new StringBuilder(256); uint pid;
            GetWindowThreadProcessId(h, out pid);
            if (GetWindowText(h, nome, nome.Capacity) > 0)
                dados.Add(pid + (IsWindowVisible(h) ? " " : " (oculta) ") + nome);
            return true;
        }, IntPtr.Zero);
        return dados.ToArray();
    }
    public static AutomationElement Janela(int pid, string nome)
    {
        IntPtr encontrada = IntPtr.Zero;
        EnumWindows((h, unused) => {
            uint processo;
            GetWindowThreadProcessId(h, out processo);
            if (!IsWindowVisible(h) || (pid != 0 && processo != pid)) return true;
            var titulo = new StringBuilder(256);
            GetWindowText(h, titulo, titulo.Capacity);
            if (!Regex.IsMatch(titulo.ToString(), nome, RegexOptions.IgnoreCase)) return true;
            encontrada = h;
            return false;
        }, IntPtr.Zero);
        return encontrada == IntPtr.Zero ? null : AutomationElement.FromHandle(encontrada);
    }

    public static AutomationElement Controle(AutomationElement janela, ControlType tipo, string nome, bool somenteHabilitados = true)
    {
        var filtro = new PropertyCondition(AutomationElement.ControlTypeProperty, tipo);
        foreach (AutomationElement item in janela.FindAll(TreeScope.Descendants, filtro))
        {
            try
            {
                if (!item.Current.IsOffscreen && (!somenteHabilitados || item.Current.IsEnabled) &&
                    Regex.IsMatch(item.Current.Name, nome, RegexOptions.IgnoreCase)) return item;
            }
            catch (ElementNotAvailableException) { }
        }
        return null;
    }

    public static string ResumoDaRevisao(AutomationElement janela)
    {
        string resumo = "";
        EnumChildWindows(new IntPtr(janela.Current.NativeWindowHandle), (h, unused) => {
            if (!IsWindowVisible(h)) return true;
            var classe = new StringBuilder(128);
            GetClassName(h, classe, classe.Capacity);
            if (classe.ToString().IndexOf("STATIC", StringComparison.OrdinalIgnoreCase) < 0) return true;
            string texto = AutomationElement.FromHandle(h).Current.Name;
            if (texto == null || !texto.Contains("diferenças confirmadas")) return true;
            resumo = texto;
            return false;
        }, IntPtr.Zero);
        return resumo;
    }

    public static void EscolherNome(AutomationElement dialogo, string arquivo)
    {
        // The shell dialog's cmb13 (0x47c) contains the file name edit. Its label
        // is also used by inline rename in the list; name-only queries are ambiguous.
        IntPtr combo = IntPtr.Zero, edit = IntPtr.Zero;
        EnumChildWindows(new IntPtr(dialogo.Current.NativeWindowHandle), (h, unused) => {
            if (GetDlgCtrlID(h) != 0x47c || !IsWindowVisible(h)) return true;
            combo = h; return false;
        }, IntPtr.Zero);
        if (combo != IntPtr.Zero) EnumChildWindows(combo, (h, unused) => {
            var classe = new StringBuilder(128); GetClassName(h, classe, classe.Capacity);
            if (classe.ToString() != "Edit") return true;
            edit = h; return false;
        }, IntPtr.Zero);
        IntPtr res;
        if (edit == IntPtr.Zero || SendMessageTimeout(edit, 0x000C, UIntPtr.Zero, arquivo, 2, 3000, out res) == IntPtr.Zero || res == IntPtr.Zero)
            throw new InvalidOperationException("O campo de nome de arquivo do seletor não aceitou o caminho.");
    }

    // A modal button can block Invoke until the user closes its dialog.
    public static Task Invocar(AutomationElement item)
    {
        return Task.Run(() => ((InvokePattern)item.GetCurrentPattern(InvokePattern.Pattern)).Invoke());
    }

    public static void Selecionar(AutomationElement item)
    {
        ((SelectionItemPattern)item.GetCurrentPattern(SelectionItemPattern.Pattern)).Select();
    }

    public static void Marcar(AutomationElement item)
    {
        var check = (TogglePattern)item.GetCurrentPattern(TogglePattern.Pattern);
        if (check.Current.ToggleState != ToggleState.On) check.Toggle();
    }

    public static string Valor(AutomationElement item)
    {
        return ((ValuePattern)item.GetCurrentPattern(ValuePattern.Pattern)).Current.Value;
    }

    public static void FecharJanela(AutomationElement item)
    {
        ((WindowPattern)item.GetCurrentPattern(WindowPattern.Pattern)).Close();
    }
}
