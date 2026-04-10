using Tachikoma
@tachikoma_app
using Match
using AISCSteel
import AISCSteel.Shapes.IShapes.RolledIShapes as RIS
import AISCSteel.Shapes.LShapes as LS
import AISCSteel.Shapes.WTShapes as WTS
import AISCSteel.Shapes.CShapes as CS
import AISCSteel.Database: aisc_database
using StructuralUnits
using DataFrames

export aisc

const SHAPE_TYPES = ["WShape", "LShape", "WTShape", "CShape"]
const DEMAND_TYPES = ["Flexure", "Compression"]
const LSHAPE_FLEXURE_DIRECTIONS = ["+x", "+y", "-x", "-y"]
const LSHAPE_RESTRAINT_TYPES = ["fully_restrained", "unrestrained", "at_max_moment_only"]
const LEG_CONNECTED_OPTIONS = ["short", "long"]

const W_SHAPE_NAMES = begin
    df = aisc_database(RIS.WShape)
    sort!(df, :weight)
    String.(df.shape)
end
const L_SHAPE_NAMES = begin
    df = aisc_database(LS.LShape)
    sort!(df, :weight)
    String.(df.shape)
end
const WT_SHAPE_NAMES = begin
    df = aisc_database(WTS.WTShape)
    sort!(df, :weight)
    String.(df.shape)
end
const C_SHAPE_NAMES = begin
    df = aisc_database(CS.CShape)
    sort!(df, :weight)
    String.(df.shape)
end

const NAMES_BY_TYPE = Dict(
    "WShape" => W_SHAPE_NAMES,
    "LShape" => L_SHAPE_NAMES,
    "WTShape" => WT_SHAPE_NAMES,
    "CShape" => C_SHAPE_NAMES,
)

@kwdef mutable struct AISCModel <: Model
    quit::Bool = false
    tick::Int = 0
    shape_tabs::TabBar = TabBar(SHAPE_TYPES; tab_style=TabBarStyle(decoration=BoxTabs()), active=1, focused=false)
    shape_type::String = SHAPE_TYPES[1]
    shape_name::String = W_SHAPE_NAMES[1]
    demand_type::String = DEMAND_TYPES[1]
    bending_direction::String = LSHAPE_FLEXURE_DIRECTIONS[1]
    restraint_type::String = LSHAPE_RESTRAINT_TYPES[1]
    leg_connected::String = LEG_CONNECTED_OPTIONS[2]
    L_b::Float64 = 10.0
    M_u::Float64 = 100.0
    L_cx::Float64 = 10.0
    L_cy::Float64 = 20.0
    L_cz::Float64 = 20.0
    P_u::Float64 = 100.0
    L::Float64 = 10.0
    n_shapes::Int = 5
    form::Form = Form(FormField[])
    submitted::Bool = false
    submit_flash::Int = 0
end

function is_number(x)
    try
        parse(Float64, x)
        true
    catch
        false
    end
end

function _shape_names(shape_type::String)
    NAMES_BY_TYPE[shape_type]
end

function _selected_index(items::Vector{String}, value::String)
    idx = findfirst(isequal(value), items)
    idx === nothing ? 1 : idx
end

function _shape_object(shape_type::String, shape_name::String)
    @match shape_type begin
        "WShape" => RIS.WShape(shape_name)
        "LShape" => LS.LShape(shape_name)
        "WTShape" => WTS.WTShape(shape_name)
        "CShape" => CS.CShape(shape_name)
    end
end

function _calc_flexure_phi(shape_type::String, shape, L_b, direction::String, restraint_type::String)
    M_n = @match shape_type begin
        "WShape" => RIS.Flexure.calc_Mnx(shape, L_b)
        "WTShape" => WTS.Flexure.calc_Mnx(shape, L_b)
        "CShape" => CS.Flexure.calc_Mnx(shape, L_b)
        "LShape" => begin
            if direction == "+x"
                LS.Flexure.calc_positive_Mnx(shape, L_b, restraint_type, 1.0)
            elseif direction == "-x"
                LS.Flexure.calc_negative_Mnx(shape, L_b, restraint_type, 1.0)
            elseif direction == "+y"
                LS.Flexure.calc_positive_Mny(shape, L_b, restraint_type, 1.0)
            else
                LS.Flexure.calc_negative_Mny(shape, L_b, restraint_type, 1.0)
            end
        end
    end
    0.9 * M_n
end

function _calc_compression_phi(shape_type::String, shape, L_cx, L_cy, L_cz, leg_connected::String, L)
    P_n = @match shape_type begin
        "WShape" => RIS.Compression.calc_Pn(shape, L_cx, L_cy)
        "WTShape" => WTS.Compression.calc_Pn(shape, L_cx, L_cy, L_cz)
        "CShape" => CS.Compression.calc_Pn(shape, L_cx, L_cy, L_cz)
        "LShape" => LS.Compression.calc_Pn(shape, Symbol(leg_connected), L)
    end
    0.9 * P_n
end

function _build_aisc_form(m::AISCModel)
    shape_names = _shape_names(m.shape_type)
    selected_shape_idx = _selected_index(shape_names, m.shape_name)
    selected_demand_idx = _selected_index(DEMAND_TYPES, m.demand_type)

    fields = [
        FormField("Shape", DropDown(shape_names; selected=selected_shape_idx), required=true),
        FormField("Demand Type", DropDown(DEMAND_TYPES; selected=selected_demand_idx), required=true),
    ]

    if m.demand_type == "Flexure"
        push!(fields, FormField("L_b", TextInput(; text=string(m.L_b), focused=true, tick=m.tick,
            validator=s -> is_number(s) ? nothing : "Enter number"), required=true))
        if m.shape_type == "LShape"
            push!(fields, FormField("Bending Direction", DropDown(LSHAPE_FLEXURE_DIRECTIONS; selected=_selected_index(LSHAPE_FLEXURE_DIRECTIONS, m.bending_direction)), required=true))
            push!(fields, FormField("Restraint Type", DropDown(LSHAPE_RESTRAINT_TYPES; selected=_selected_index(LSHAPE_RESTRAINT_TYPES, m.restraint_type)), required=true))
        end
        push!(fields, FormField("M_u", TextInput(; text=string(m.M_u), focused=true, tick=m.tick,
            validator=s -> is_number(s) ? nothing : "Enter number"), required=true))
    else
        if m.shape_type == "LShape"
            push!(fields, FormField("Length L", TextInput(; text=string(m.L), focused=true, tick=m.tick,
                validator=s -> is_number(s) ? nothing : "Enter number"), required=true))
            push!(fields, FormField("Leg Connected", DropDown(LEG_CONNECTED_OPTIONS; selected=_selected_index(LEG_CONNECTED_OPTIONS, m.leg_connected)), required=true))
            push!(fields, FormField("Pu", TextInput(; text=string(m.P_u), focused=true, tick=m.tick,
                validator=s -> is_number(s) ? nothing : "Enter number"), required=true))
        else
            push!(fields, FormField("L_cx", TextInput(; text=string(m.L_cx), focused=true, tick=m.tick,
                validator=s -> is_number(s) ? nothing : "Enter number"), required=true))
            push!(fields, FormField("L_cy", TextInput(; text=string(m.L_cy), focused=true, tick=m.tick,
                validator=s -> is_number(s) ? nothing : "Enter number"), required=true))
            if m.shape_type in ("WTShape", "CShape")
                push!(fields, FormField("L_cz", TextInput(; text=string(m.L_cz), focused=true, tick=m.tick,
                    validator=s -> is_number(s) ? nothing : "Enter number"), required=true))
            end
            push!(fields, FormField("Pu", TextInput(; text=string(m.P_u), focused=true, tick=m.tick,
                validator=s -> is_number(s) ? nothing : "Enter number"), required=true))
        end
    end

    push!(fields, FormField("Results Count", TextInput(; text=string(m.n_shapes), focused=true, tick=m.tick,
        validator=s -> (is_number(s) && parse(Int, s) > 0) ? nothing : "Enter integer"), required=true))

    Form(fields; submit_label="Calculate",
        block=Block(title="AISC Demand Input", border_style=tstyle(:border), title_style=tstyle(:title)),
        tick=m.tick)
end



should_quit(m::AISCModel) = m.quit

function _current_form_values(m::AISCModel)
    try
        value(m.form)
    catch
        Dict{String, Any}()
    end
end

function _apply_form_changes!(m::AISCModel, vals::Dict{String, Any})
    if haskey(vals, "Shape")
        m.shape_name = vals["Shape"]
    end
    if haskey(vals, "Demand Type")
        m.demand_type = vals["Demand Type"]
    end
    if haskey(vals, "Bending Direction")
        m.bending_direction = vals["Bending Direction"]
    end
    if haskey(vals, "Restraint Type")
        m.restraint_type = vals["Restraint Type"]
    end
    if haskey(vals, "Leg Connected")
        m.leg_connected = vals["Leg Connected"]
    end
    if haskey(vals, "Results Count") && is_number(vals["Results Count"])
        m.n_shapes = parse(Int, vals["Results Count"])
    end
end

function update!(m::AISCModel, evt::KeyEvent)
    if evt.key == :char && evt.char == '\x12'
        m.form = _build_aisc_form(m)
        m.submitted = false
        m.submit_flash = 0
        return
    end

    if evt.key == :char && evt.char in ['1', '2', '3', '4']
        idx = parse(Int, String(evt.char))
        m.shape_tabs.active = idx
        m.shape_type = SHAPE_TYPES[idx]
        m.shape_name = _shape_names(m.shape_type)[1]
        m.form = _build_aisc_form(m)
        return
    end

    handled = handle_key!(m.form, evt)
    vals = _current_form_values(m)
    old_shape = m.shape_name
    old_demand = m.demand_type

    _apply_form_changes!(m, vals)

    if m.shape_name != old_shape || m.demand_type != old_demand
        m.shape_tabs.active = findfirst(isequal(m.shape_type), SHAPE_TYPES) === nothing ? 1 : findfirst(isequal(m.shape_type), SHAPE_TYPES)
        m.form = _build_aisc_form(m)
        return
    end

    cur = current(m.form.focus)
    is_submit_press = cur === m.form.submit_button &&
                      (evt.key == :enter || (evt.key == :char && evt.char == ' '))

    if is_submit_press && handled && valid(m.form)
        m.submitted = true
        m.submit_flash = 90
    end

    if !handled
        evt.key == :escape && (m.quit = true)
    end
end

function _render_results!(buf::Buffer, inner::Rect, y::Int, rows, label_style, value_style)
    if isempty(rows)
        set_string!(buf, inner.x, y, "No matching sections found.", tstyle(:error))
        return y + 1
    end
    set_string!(buf, inner.x, y, "Top optimum members:", label_style)
    y += 1
    set_string!(buf, inner.x, y, "Shape    Weight    Capacity    DCR", value_style)
    y += 1
    for row in rows
        if y > bottom(inner)
            break
        end
        text = string(row.shape, "    ", round(row.weight, digits=2), " lb/ft    ", row.capacity, "    ", row.dcr)
        set_string!(buf, inner.x, y, text, value_style; max_x=right(inner))
        y += 1
    end
    return y
end

function _optimum_flexure(shape_type::String, L_b, M_u, m::AISCModel)
    rows = []
    for shape_name in _shape_names(shape_type)
        shape = _shape_object(shape_type, shape_name)
        ϕM_n = _calc_flexure_phi(shape_type, shape, L_b, m.bending_direction, m.restraint_type)
        if ϕM_n >= M_u
            weight = ustrip(shape.weight)
            push!(rows, (shape=shape_name, weight=weight, capacity=string(round(ustrip(ϕM_n), digits=2)), dcr=round(ustrip(M_u/ϕM_n), digits=3)))
            if length(rows) >= m.n_shapes
                break
            end
        end
    end
    rows
end

function _optimum_compression(shape_type::String, L_cx, L_cy, L_cz, leg_connected::String, L, P_u, m::AISCModel)
    rows = []
    for shape_name in _shape_names(shape_type)
        shape = _shape_object(shape_type, shape_name)
        ϕP_n = _calc_compression_phi(shape_type, shape, L_cx, L_cy, L_cz, leg_connected, L)
        if ϕP_n >= P_u
            weight = ustrip(shape.weight)
            push!(rows, (shape=shape_name, weight=weight, capacity=string(round(ustrip(ϕP_n), digits=2)), dcr=round(ustrip(P_u/ϕP_n), digits=3)))
            if length(rows) >= m.n_shapes
                break
            end
        end
    end
    rows
end

function view(m::AISCModel, f::Frame)
    if isempty(m.form.fields)
        m.form = _build_aisc_form(m)
    end

    m.tick += 1
    m.form.tick = m.tick
    m.form.submit_button.tick = m.tick
    if m.submit_flash > 0
        m.submit_flash -= 1
    end
    buf = f.buffer

    rows = split_layout(Layout(Vertical, [Fixed(1), Fixed(tab_height(m.shape_tabs.tab_style.decoration)), Fill(), Fixed(1)]), f.area)
    length(rows) < 4 && return
    title_area, tabs_area, body_area, footer_area = rows

    title = "AISC Steel App"
    hx = title_area.x + max(0, (title_area.width - length(title)) ÷ 2)
    set_string!(buf, hx, title_area.y, title, tstyle(:title, bold=true))

    render(m.shape_tabs, tabs_area, buf)

    cols = split_layout(Layout(Horizontal, [Percent(55), Fill()]), body_area)
    length(cols) < 2 && return
    form_area, preview_area = cols

    render(m.form, form_area, buf)
    _render_preview!(buf, preview_area, m)

    render(StatusBar(
        left=[Span("  [1-4]shape [Tab/S-Tab]navigate [Ctrl-r]reset ", tstyle(:text_dim))],
        right=[Span("[Esc]quit ", tstyle(:text_dim))],
    ), footer_area, buf)
end

function _render_preview!(buf::Buffer, area::Rect, m::AISCModel)
    block = Block(title="Preview", border_style=tstyle(:border), title_style=tstyle(:title))
    inner = render(block, area, buf)
    (inner.width < 4 || inner.height < 2) && return

    y = inner.y
    is_valid = valid(m.form)

    if is_valid
        set_string!(buf, inner.x, y, "✓ Valid", tstyle(:success, bold=true))
    else
        set_string!(buf, inner.x, y, "✗ Invalid", tstyle(:error, bold=true))
    end
    y += 2

    if m.submitted && m.submit_flash > 0
        set_string!(buf, inner.x, y, "Submitted!", tstyle(:accent, bold=true))
        y += 2
    end

    if is_valid
        vals = value(m.form)
        shape_type = m.shape_type
        shape_name = vals["Shape"]
        shape = _shape_object(shape_type, shape_name)
        demand_type = vals["Demand Type"]

        label_style = tstyle(:text_dim)
        value_style = tstyle(:text)

        if demand_type == "Flexure"
            L_b = parse(Float64, vals["L_b"]) * ft
            M_u = parse(Float64, vals["M_u"]) * kip*ft
            ϕM_n = _calc_flexure_phi(shape_type, shape, L_b, get(vals, "Bending Direction", m.bending_direction), get(vals, "Restraint Type", m.restraint_type))
            DCR = ϕM_n != 0 ? round(ustrip(M_u / ϕM_n), digits=3) : 0

            y = _print_values("Shape", shape_name, buf, inner, label_style, value_style, y)
            y = _print_values("Demand", M_u, buf, inner, label_style, value_style, y)
            y = _print_values("ϕM_n", ϕM_n, buf, inner, label_style, value_style, y)
            y = _print_values("DCR", DCR, buf, inner, label_style, value_style, y)
            y += 1
            results = _optimum_flexure(shape_type, L_b, M_u, m)
            _render_results!(buf, inner, y, results, label_style, value_style)
        else
            if shape_type == "LShape"
                L = parse(Float64, vals["Length L"]) * ft
                leg_connected = vals["Leg Connected"]
                P_u = parse(Float64, vals["Pu"]) * kip
                ϕP_n = _calc_compression_phi(shape_type, shape, 0ft, 0ft, 0ft, leg_connected, L)
                DCR = ϕP_n != 0 ? round(ustrip(P_u / ϕP_n), digits=3) : 0
                y = _print_values("Shape", shape_name, buf, inner, label_style, value_style, y)
                y = _print_values("Demand", P_u, buf, inner, label_style, value_style, y)
                y = _print_values("ϕP_n", ϕP_n, buf, inner, label_style, value_style, y)
                y = _print_values("DCR", DCR, buf, inner, label_style, value_style, y)
                y += 1
                results = _optimum_compression(shape_type, 0ft, 0ft, 0ft, leg_connected, L, P_u, m)
                _render_results!(buf, inner, y, results, label_style, value_style)
            else
                L_cx = parse(Float64, vals["L_cx"]) * ft
                L_cy = parse(Float64, vals["L_cy"]) * ft
                L_cz = haskey(vals, "L_cz") ? parse(Float64, vals["L_cz"]) * ft : max(L_cx, L_cy)
                P_u = parse(Float64, vals["Pu"]) * kip
                ϕP_n = _calc_compression_phi(shape_type, shape, L_cx, L_cy, L_cz, m.leg_connected, 0ft)
                DCR = ϕP_n != 0 ? round(ustrip(P_u / ϕP_n), digits=3) : 0
                y = _print_values("Shape", shape_name, buf, inner, label_style, value_style, y)
                y = _print_values("Demand", P_u, buf, inner, label_style, value_style, y)
                y = _print_values("ϕP_n", ϕP_n, buf, inner, label_style, value_style, y)
                y = _print_values("DCR", DCR, buf, inner, label_style, value_style, y)
                y += 1
                results = _optimum_compression(shape_type, L_cx, L_cy, L_cz, m.leg_connected, 0ft, P_u, m)
                _render_results!(buf, inner, y, results, label_style, value_style)
            end
        end
    end
end

function _print_values(label, val, buf, inner, label_style, value_style, y)
    y > bottom(inner) && return y
    display_val = _format_preview_value(val)
    set_string!(buf, inner.x, y, "$(label): ", label_style; max_x=right(inner))
    vx = inner.x + length(label) + 2
    set_string!(buf, vx, y, display_val, value_style; max_x=right(inner))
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
    m = AISCModel()
    m.form = _build_aisc_form(m)
    app(m)
end

aisc()
