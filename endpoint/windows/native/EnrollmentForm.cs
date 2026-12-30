namespace AnySpaceEndpoint;

internal sealed class EnrollmentForm : Form
{
    private readonly TextBox code=new(){UseSystemPasswordChar=true,Width=360};
    private readonly ComboBox properties=new(){DropDownStyle=ComboBoxStyle.DropDownList,Width=490};
    private readonly Button load=new(){Text="Load properties",Width=122,Height=30};
    private readonly Button install=new(){Text="Enroll && install monitoring",Enabled=false,Width=230,Height=30};
    private readonly Button cancel=new(){Text="Cancel",DialogResult=DialogResult.Cancel,Width=120,Height=30};
    private readonly Label status=new(){AutoSize=false,Width=490,Height=46};
    private string verifiedCode="";
    internal string PropertyName=>properties.SelectedItem as string??"";
    internal string TakeCode(){var value=verifiedCode;verifiedCode="";code.Clear();return value;}

    internal EnrollmentForm()
    {
        Text="AnySpace V.3 - Endpoint monitoring";
        StartPosition=FormStartPosition.CenterScreen;
        FormBorderStyle=FormBorderStyle.FixedDialog;
        ClientSize=new Size(535,315);
        MinimizeBox=false; MaximizeBox=false;
        Font=new Font("Segoe UI",10);
        var instruction=new Label{Text="Enter the one-time enrollment code issued by your IT administrator.",AutoSize=false,Width=490,Height=38};
        instruction.Location=new Point(18,16);
        code.Location=new Point(18,55);load.Location=new Point(386,52);
        properties.Location=new Point(18,103);
        var privacy=new Label{Text="Reports hardware, software, OS updates, protection status, IP addresses and local account names to NHG OneSpace. From there IT can update Windows and Google Chrome, restart or shut down this computer. Nothing else can be run on it.",AutoSize=false,Width=490,Height=76,Location=new Point(18,142)};
        status.Location=new Point(18,223);
        cancel.Location=new Point(18,270);install.Location=new Point(278,270);
        Controls.AddRange(new Control[]{instruction,code,load,properties,privacy,status,cancel,install});
        CancelButton=cancel;
        code.TextChanged+=(_,_)=>{verifiedCode="";properties.Items.Clear();install.Enabled=false;status.Text="";};
        properties.SelectedIndexChanged+=(_,_)=>install.Enabled=verifiedCode.Length>0 && properties.SelectedIndex>=0;
        load.Click+=async (_,_)=>await LoadProperties();
        install.Click+=(_,_)=>{
            if(verifiedCode.Length>0&&properties.SelectedIndex>=0){DialogResult=DialogResult.OK;Close();}
        };
    }

    private async Task LoadProperties()
    {
        var value=code.Text.Trim();
        if(value.Length is <1 or >512){status.Text="Enter a valid enrollment code.";return;}
        load.Enabled=false;code.Enabled=false;install.Enabled=false;properties.Items.Clear();verifiedCode="";
        status.Text="Loading properties from OneSpace…";
        try
        {
            var results=await Agent.LoadProperties(value);
            if(IsDisposed) return;
            if(results.Length==0){status.Text="No authorized properties are available for this code.";return;}
            verifiedCode=value;
            properties.Items.AddRange(results);
            properties.SelectedIndex=0;
            status.Text="Select the property for this endpoint.";
        }
        catch
        {
            if(!IsDisposed) status.Text="Unable to verify the enrollment code or connect to OneSpace. Contact IT.";
        }
        finally
        {
            if(!IsDisposed){code.Enabled=true;load.Enabled=true;}
        }
    }
}
