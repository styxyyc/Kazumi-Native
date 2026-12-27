using Microsoft.Win32;
using System.Text.Json;
using System.Text.Json.Nodes;
using System.Windows;
using System.Windows.Controls;
using static Kazumi.Design;

namespace Kazumi;

public partial class MainWindow
{
    private void EditRule(string value, Action back, InstalledRule? original = null, bool form = false, Action? saved = null)
    {
        JsonObject? data = null;
        if (form)
        {
            if (!value.TrimStart().StartsWith('{'))
            {
                var rules = RuleDraft.Import([value]);
                if (rules.Count != 1) throw new InvalidDataException("多条规则请直接检查，表单只编辑一条。");
                value = rules[0].Json;
            }
            data = JsonNode.Parse(value,documentOptions:new JsonDocumentOptions { MaxDepth = 32 })?.AsObject()
                ?? throw new InvalidDataException("无法显示表单，请检查 JSON。");
            if (data.Count > 120) throw new InvalidDataException("字段较多，请直接编辑 JSON。");
        }
        ShowSheet(original == null ? "添加规则" : "编辑规则");
        var controls = new List<Action>();
        TextBox? raw = null;
        string Value()
        {
            if (!form) return raw!.Text;
            foreach (var apply in controls) apply();
            return data!.ToJsonString(RuleDraft.Format);
        }
        void Check() => BookTry(() =>
        {
            var input = Value();
            var drafts = RuleDraft.Import([input]);
            PreviewRules(drafts,() => EditRule(input,back,original,form,saved),saved ?? back,original);
        });
        Dialog.Children.Add(BookBar(BookButton("检查规则",Check,true),
            BookButton(form ? "切换到 JSON" : "切换到表单",() => BookTry(() => EditRule(Value(),back,original,!form,saved))),
            BookButton("取消",back)));
        if (!form)
        {
            Dialog.Children.Add(Para("粘贴单条 JSON、规则数组或 kazumi:// 分享链接。检查时只读本机内容。").Gap(b:9));
            raw = RuleBox("规则 JSON 或分享链接",value,240);
            raw.Loaded += (_,_) => raw.Focus();
            Dialog.Children.Add(raw);
            return;
        }
        Dialog.Children.Add(Para("表单保留扩展字段。嵌套配置可直接编辑 JSON，新增字段请切换到 JSON。").Gap(b:12));
        foreach (var (key, node) in data!)
        {
            var kind = node?.GetValueKind() ?? JsonValueKind.Null;
            var label = key switch
            {
                "name" => "名称", "version" => "版本", "api" => "规则 API", "baseURL" => "站点地址",
                "searchURL" => "搜索地址", "searchList" => "结果行", "searchName" => "片名",
                "searchResult" => "详情链接", "chapterRoads" => "线路", "chapterResult" => "分集",
                "useWebview" => "解析网页", "useNativePlayer" => "原生播放", "muliSources" => "多线路",
                "searchMode" => "搜索模式", "chapterMode" => "分集模式", "type" => "类别",
                "searchApiConfig" => "搜索请求", "chapterApiConfig" => "分集请求", _ => key
            };
            if (label != key) label += "  ·  " + key;
            if (kind is JsonValueKind.True or JsonValueKind.False)
            {
                var check = new CheckBox { IsChecked = node!.GetValue<bool>(), Content = Text(label,13) };
                Dialog.Children.Add(check.Gap(b:12));
                controls.Add(() => data[key] = check.IsChecked == true);
            }
            else if (kind == JsonValueKind.String)
            {
                var field = Field(label,node!.GetValue<string>());
                controls.Add(() => data[key] = field.Text);
            }
            else
            {
                var complex = kind is JsonValueKind.Object or JsonValueKind.Array;
                Dialog.Children.Add(Text(label,13,Muted).Gap(b:6));
                var field = RuleBox(label,node?.ToJsonString(RuleDraft.Format) ?? "null",complex ? 150 : 50);
                Dialog.Children.Add(field);
                controls.Add(() =>
                {
                    var parsed = JsonNode.Parse(field.Text);
                    if (kind != JsonValueKind.Null && parsed?.GetValueKind() != kind)
                        throw new InvalidDataException($"请检查「{key}」的类型。");
                    data[key] = parsed;
                });
            }
        }
        Dialog.Children.Add(BookButton("检查规则",Check,true));
    }

    private void TestRuleLocal(RuleDraft draft,Action back,bool sample = false)
    {
        var ct = ShowSheet("离线测试");
        Dialog.Children.Add(BookBar(BookButton("返回",back),BookButton("编辑规则",() => BookTry(() => EditRule(draft.Json,back,form:true)))));
        Dialog.Children.Add(Para("只在本机解析 HTML 或 JSON，不会请求网站或播放视频。").Gap(b:8));
        var code = new RuleClient(draft.Json);
        var manual = Field("可选的 @source，留空使用首条结果");
        var search = Sample("搜索响应",sample ? RuleBookSamples.Search : "");
        var detail = Sample("分集响应",sample ? RuleBookSamples.Episodes : "");
        var result = new StackPanel();
        var run = BookButton("运行本地测试",null,true);
        run.Click += async (_,_) =>
        {
            string first = search.Text, second = detail.Text, source = manual.Text.Trim();
            run.IsEnabled = false;
            result.Children.Clear();
            try
            {
                if (string.IsNullOrWhiteSpace(first) && string.IsNullOrWhiteSpace(second))
                    throw new InvalidDataException("请先输入搜索响应或分集响应。");
                var parsed = await Task.Run(() =>
                {
                    List<MatchResult> matches = string.IsNullOrWhiteSpace(first) ? [] : code.ParseSearch(first);
                    string key = source.Length > 0 ? source : matches.FirstOrDefault()?.Key ?? "";
                    if (key.Length == 0 && !string.IsNullOrWhiteSpace(second))
                        throw new InvalidDataException("没有匹配的作品，请填写 @source 后重试。");
                    List<SourceLine> lines = string.IsNullOrWhiteSpace(second) ? [] : code.ParseEpisodes(second,key);
                    return (matches,lines);
                },ct);
                if (ct.IsCancellationRequested) return;
                result.Children.Add(Para($"搜索命中 {parsed.matches.Count} 部",15,Pale).Gap(t:8));
                foreach (var hit in parsed.matches.Take(12))
                    result.Children.Add(Para(hit.Title + "  ·  " + hit.Key,13));
                RuleLineReport(result,parsed.lines);
                SheetScroll.ScrollToBottom();
            }
            catch (Exception ex) { if (!ct.IsCancellationRequested) result.Children.Add(Para(BookError(ex),14,Amber)); }
            finally { run.IsEnabled = true; }
        };
        Dialog.Children.Add(run);
        Dialog.Children.Add(result);

        TextBox Sample(string label,string body)
        {
            var field = RuleBox(label,body,94);
            var import = BookButton("从文件读取",() => BookTry(() =>
            {
                var picker = new OpenFileDialog { Filter = "离线样本|*.html;*.htm;*.json;*.txt|所有文件|*.*" };
                if (picker.ShowDialog(this) != true) return;
                if (new FileInfo(picker.FileName).Length > RuleDraft.MaxInputBytes) throw new InvalidDataException("样本不能超过 2 MiB。");
                field.Text = File.ReadAllText(picker.FileName);
            }));
            Dialog.Children.Add(Row(Text(label,13,Muted).Gap(r:12),import));
            Dialog.Children.Add(field);
            return field;
        }
    }

    private static void RuleLineReport(Panel result,List<SourceLine> lines)
    {
        result.Children.Add(Para($"{lines.Count} 条线路   ·   共 {lines.Sum(line => line.Episodes.Count)} 集",15,Pale).Gap(t:10));
        foreach (var line in lines.Take(20))
        {
            result.Children.Add(Para($"{line.Title}   ·   {line.Episodes.Count} 集",14,Amber).Gap(t:5));
            foreach (var ep in line.Episodes.Take(6))
                result.Children.Add(Text(ep.Title + "    " + ep.Url,13,Muted).Gap(t:3));
        }
    }

    private void TestRuleOnline(RuleDraft draft,Action back)
    {
        var ct = ShowSheet("在线测试");
        Dialog.Children.Add(BookButton("返回",back));
        Dialog.Children.Add(Para("仅在点击搜索后发送关键词，选择结果后请求分集。不加载视频。").Gap(b:6));
        Dialog.Children.Add(Para(draft.Targets,13,Amber).Gap(b:12));
        var keyword = Field("搜索词",focus:true);
        var client = new RuleClient(draft.Json);
        var list = new StackPanel();
        var run = BookButton("搜索",null,true);
        run.Click += async (_,_) =>
        {
            if (keyword.Text.Trim().Length == 0) { Notify("请输入关键词。"); return; }
            list.Children.Clear();
            run.IsEnabled = false;
            try
            {
                var matches = await client.SearchAsync(keyword.Text.Trim(),ct);
                if (ct.IsCancellationRequested) return;
                list.Children.Add(Para($"找到 {matches.Count} 部作品，点击标题测试分集。").Gap(b:10));
                foreach (var match in matches)
                {
                    var item = Choice("screen",match.Title,match.Key,() => FetchLines(match));
                    item.IsEnabled = client.IsTrustedMatch(match.Key);
                    list.Children.Add(item);
                }
            }
            catch (Exception e) { if (!ct.IsCancellationRequested) list.Children.Add(Para(BookError(e),14,Amber)); }
            finally { run.IsEnabled = true; }
        };
        Dialog.Children.Add(run);
        Dialog.Children.Add(list);

        async void FetchLines(MatchResult match)
        {
            if (!client.IsTrustedMatch(match.Key)) return;
            list.IsEnabled = run.IsEnabled = false;
            try
            {
                var lines = await client.EpisodesAsync(match.Key,ct);
                if (ct.IsCancellationRequested) return;
                list.Children.Clear();
                list.Children.Add(Para(match.Title));
                RuleLineReport(list,lines);
            }
            catch (Exception e) { if (!ct.IsCancellationRequested) Notify(BookError(e)); }
            finally { list.IsEnabled = run.IsEnabled = true; }
        }
    }
}
