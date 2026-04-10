module AISC
using DataFrames
using Tachikoma
@tachikoma_app
using Match
using AISCSteel
import AISCSteel.Shapes.IShapes.RolledIShapes as RIS
import AISCSteel.Database: aisc_database
using StructuralUnits

# using Plots
# unicodeplots()
export aisc, form_demo


##############################################################################
# AISC
##############################################################################

df = aisc_database(RIS.WShape)
names = String.(df.shape)

wshapes = aisc_database(RIS.WShape) do wshapes
    sort!(wshapes, :weight)
end

function is_number(x)
    try parse(Float64, x)
        true
    catch
        false
    end
end


function _optimum_flexure(wshapes, L_b, M_u, n_shapes)

    shapes = String[]
    weights = Float64[]
    M_us = Float64[]
    ϕM_ns = Float64[]
    DCRs = Float64[]
    
    count = 0
    for w_data in eachrow(wshapes)
        w = RIS.WShape(w_data.shape)
        ϕM_n = RIS.Flexure.calc_Mnx(w, L_b) * 0.9
        if ϕM_n >= M_u
            push!(shapes, w_data.shape)
            push!(weights, w.weight.val)
            M_u_round = round(kip*ft, M_u, sigdigits=3)
            push!(M_us, M_u_round.val)
            ϕM_n_round = round(kip*ft, ϕM_n, sigdigits=3)
            push!(ϕM_ns, ϕM_n_round.val)
            DCR = round( M_u / ϕM_n, sigdigits=3)
            push!(DCRs, DCR)
            count += 1
            if count >= n_shapes
                break
            end
        end
    end

    df = DataFrame(
        "Shape" => shapes,
        "Weight (lb/ft)" => weights,
        "M_u (kip-ft)" => M_us,
        "ϕM_n (kip-ft)" => ϕM_ns,
        "DCR" => DCRs,
    )
    return df
end

# Step 1: The Model
function _build_aisc_form(tick)
    Form([
        FormField("WShape", DropDown(names)),
        FormField("L_b",   TextInput(; text="10", focused=true, tick=tick,
                    validator=s -> is_number(s) ? nothing : "Enter number");
                    required=true),
        FormField("M_u",   TextInput(; text="100", focused=true, tick=tick,
                    validator=s -> is_number(s) ? nothing : "Enter number");
                    required=true),
    ];
        submit_label="Submit",
        block=Block(title="WShape Data", border_style=tstyle(:border),
                    title_style=tstyle(:title)),
        tick=tick,
    )
end


@kwdef mutable struct AISCModel <: Model
    quit::Bool = false
    tick::Int = 0
    wshape::RIS.WShape = RIS.WShape("W10x12")   # banked score
    L_b::typeof(1.0ft) = 10.0ft                         # points at risk this turn
    M_u::typeof(1.0kip*ft) = 100.0kip*ft                        # dice rolls this turn
    form::Form = _build_aisc_form(0)
    submitted::Bool = false
    submit_flash::Int = 0 
    wshapes::DataFrame = wshapes
    optimum_shapes::DataTable = DataTable(DataFrame())
end


should_quit(m::AISCModel) = m.quit



# Step 3: Handling Events
function update!(m::AISCModel, evt::KeyEvent)
    # Ctrl-r resets the form
    if evt.key == :char && evt.char == '\x12'  # Ctrl-R
        m.form = _build_form(m.tick)
        m.submitted = false
        m.submit_flash = 0
        return
    end

    # Detect submit: if focused widget is the submit button and key is Enter
    cur = current(m.form.focus)
    is_submit_press = cur === m.form.submit_button &&
                      (evt.key == :enter || (evt.key == :char && evt.char == ' '))

    handled = handle_key!(m.form, evt)

    if is_submit_press && handled && valid(m.form)
        m.submitted = true
        m.submit_flash = 90  # ~3 seconds at 30fps
        m.optimum_shapes = DataTable(_optimum_flexure(m.wshapes, m.L_b, m.M_u, 5))
    end

    # If the form didn't consume the key, check for quit
    if !handled
        evt.key == :escape && (m.quit = true)
    end
end

# Step 4: Rendering

## Layout
function view(m::AISCModel, f::Frame)
    m.tick += 1
    m.form.tick = m.tick
    m.form.submit_button.tick = m.tick
    if m.submit_flash > 0
        m.submit_flash -= 1
    end
    buf = f.buffer

    # Layout: header | [form | preview] | footer
    rows = split_layout(Layout(Vertical, [Fixed(1), Fill(), Fixed(1)]), f.area)
    length(rows) < 3 && return
    header_area = rows[1]
    body_area   = rows[2]
    footer_area = rows[3]

    # ── Header ──
    title = "AISC WShape Calculator"
    hx = header_area.x + max(0, (header_area.width - length(title)) ÷ 2)
    set_string!(buf, hx, header_area.y, title, tstyle(:title, bold=true))

    # ── Body: form + preview ──
    cols = split_layout(Layout(Horizontal, [Percent(55), Fill()]), body_area)
    length(cols) < 2 && return
    form_area    = cols[1]
    preview_body = cols[2]
    preview_rows = split_layout(Layout(Vertical, [Percent(50), Fill()]), preview_body)
    preview_area = preview_rows[1]
    preview_datatable = preview_rows[2]

    # Render form
    render(m.form, form_area, buf)

    # Render preview panel
    _render_preview!(buf, preview_area, m)

    _render_table!(buf, preview_datatable, m)

    # ── Footer ──
    render(StatusBar(
        left=[Span("  [Tab/S-Tab]navigate [Ctrl-r]reset ", tstyle(:text_dim))],
        right=[Span("[Esc]quit ", tstyle(:text_dim))],
    ), footer_area, buf)
end

function _render_preview!(buf::Buffer, area::Rect, m::AISCModel)
    block = Block(title="Preview",
                  border_style=tstyle(:border),
                  title_style=tstyle(:title))
    inner = render(block, area, buf)    
    (inner.width < 4 || inner.height < 2) && return

    y = inner.y

    # Validity indicator
    is_valid = valid(m.form)

    if is_valid
        set_string!(buf, inner.x, y, "✓ Valid", tstyle(:success, bold=true))
    else
        set_string!(buf, inner.x, y, "✗ Invalid", tstyle(:error, bold=true))
    end
    y += 2

    # Submit flash
    if m.submit_flash > 0
        set_string!(buf, inner.x, y, "Submitted!", tstyle(:accent, bold=true))
        y += 2
    end

    # Key-value pairs from form
    if is_valid
        vals = value(m.form)
        m.wshape = RIS.WShape(vals["WShape"])
        m.L_b = parse(Float64, vals["L_b"])*ft
        m.M_u = parse(Float64, vals["M_u"])*kip*ft
        M_nx = RIS.Flexure.calc_Mnx(m.wshape, m.L_b)
        ϕM_nx = round(kip*ft, M_nx*0.9, digits=2)
        DCR = round(m.M_u/ϕM_nx,digits=2)


        label_style = tstyle(:text_dim)
        value_style = tstyle(:text)

        # # Generic Printing of all vals (alphabetical order)
        # for (label, val) in sort(collect(vals); by=first)
        #     y > bottom(inner) && break
        #     display_val = _format_preview_value(val)
        #     set_string!(buf, inner.x, y, "$(label): ", label_style;
        #                 max_x=right(inner))
        #     vx = inner.x + length(label) + 2
        #     set_string!(buf, vx, y, display_val, value_style;
        #                 max_x=right(inner))
        #     y += 1
        # end
        y = _print_values("WShape", vals["WShape"], buf, inner, label_style, value_style, y)
        y = _print_values("L_b", m.L_b, buf, inner, label_style, value_style, y)
        y = _print_values("M_u", m.M_u, buf, inner, label_style, value_style, y)
        y = _print_values("ϕM_nx", ϕM_nx, buf, inner, label_style, value_style, y)
        y = _print_values("DCR", DCR, buf, inner, label_style, value_style, y)


        y += 1
        if DCR < 1.0
            set_string!(buf, inner.x, y, "✓ OK", tstyle(:success, bold=true))
        else
            set_string!(buf, inner.x, y, "✗ NG", tstyle(:error, bold=true))
        end
    end


end


function _render_table!(buf::Buffer, area::Rect, m::AISCModel)
    block = Block(title="Optimum Shapes",
                  border_style=tstyle(:border),
                  title_style=tstyle(:title))
    inner = render(block, area, buf)    
    render(m.optimum_shapes, inner, buf)

end

function _print_values(label, val, buf, inner, label_style, value_style, y)
    y > bottom(inner) && return y
    display_val = _format_preview_value(val)
    set_string!(buf, inner.x, y, "$(label): ", label_style;
                max_x=right(inner))
    vx = inner.x + length(label) + 2
    set_string!(buf, vx, y, display_val, value_style;
                max_x=right(inner))
    y += 1
    return y
end

function _format_preview_value(val)
    if val isa Bool
        val ? "yes" : "no"
    elseif val isa Int
        string(val)
    elseif val isa String
        isempty(val) ? "(empty)" : val
    else
        string(val)
    end
end

function aisc()
    app(AISCModel())
end

end
