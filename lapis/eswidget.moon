import Widget, is_mixins_class, element from require "lapis.html"
import underscore from require "lapis.util"

import types, is_type from require "tableshape"

-- This is support for < lapis 1.11
unless is_mixins_class
  is_mixins_class = (cls) -> rawget(cls, "_mixins_class") == true

-- The methods marked with this are called by the buffer as they are, they
-- write to the buffer without using the names that its scope provides. It
-- does nothing on a lapis that doesn't have it
_mark_direct = require("lapis.html")._mark_direct or (fn) -> fn

import to_json from require "lapis.util"

-- convert bare table to a tableshape object for handling prop_types
-- this supports a lazy prop type that converts functions to types
convert_prop_types = do
  resolve_prop_type = (fn, ...) ->
    if type(fn) == "function"
      fn ...
    else
      fn

  (cls, tbl) ->
    resolved_types = {k, resolve_prop_type(v, k, cls) for k,v in pairs tbl}

    t = types.shape resolved_types, {
      check_all: true
    }

    types.annotate t, {
      format_error: (value, err) => "#{cls.__name}: #{err}"
    }

import RENDER_PROPS_KEY from require "lapis.eswidget.prop_types"

class ESWidget extends Widget
  widget_enclosing_element: "div"

  @widget_name: => underscore @__name or "some_widget"
  @widget_class_name: => "#{@widget_name!}_widget"

  @widget_class_list: =>
    if @ == ESWidget
      return

    if is_mixins_class @
      return @__parent\widget_class_list!

    return @widget_class_name!, @__parent\widget_class_list!

  @asset_packages: {} -- the packages this widget will be placed into

  -- staic ES module initialization
  -- @@es_module: [[]]

  @es_module_init_function_name: => "init_#{@__name}"

  -- This requires a Lua module and also adds the module name to the depedency
  -- array. Dependency array is then inserted as imports when compiling the es
  @require: (path) =>
    required = require path

    -- only add to dependency list if the required widget has a es_module
    if rawget required, "es_module"
      unless rawget @, "es_module"
        @es_module = ""

      deps = rawget @, "es_module_dependencies"
      unless deps
        -- clone the parent class dependencies
        deps = if @es_module_dependencies
          {unpack @es_module_dependencies}
        else
          {}
        @es_module_dependencies = deps

      table.insert deps, path

    required

  -- this splits apart the js_init into two parts
  -- js_init must be a class method
  -- TODO: this is pretty janky, as it doesn't undertsand the syntax of the
  -- import statement. It only just pulls the lines that begin with import to
  -- the top
  @compile_es_module: =>
    -- TODO: how should this work with inheriting?

    -- minimally we can inherit dependencies
    deps = @es_module_dependencies

    return nil, "no @@es_module or @@es_module_dependencies" unless rawget(@, "es_module") or deps

    -- split import and non-import statemetns
    import_lines = {}
    code_lines = {}

    if deps
      for path in *deps
        import_path = path\gsub "%.", "/"
        table.insert import_lines, "import \"#{import_path}\""

    if @es_module
      assert type(@es_module) == "string", "@es_module must be a string"

      import trim from require "lapis.util"

      for line in @es_module\gmatch "([^\r\n]+)"
        continue if line\match "^%s*$"

        if line\match "^%s*import[^(]"
          table.insert import_lines, trim line
        else
          table.insert code_lines, line

    table.concat {
      table.concat import_lines,  "\n"
      "window.#{@es_module_init_function_name!} = function(widget_selector, widget_params) {"
      table.concat code_lines, "\n"
      "}"
    }, "\n"

  render: (...) =>
    props = @props -- remember props parsed from constructor

    if render_props = @[RENDER_PROPS_KEY]
      helper_scope = setmetatable {}, __index: (helper_scope, name) ->
        -- NOTE: we *must* store the result on scope directly, as that will become the props object
        with v = @_find_helper name
          helper_scope[name] = v
          v

      @props = assert render_props\transform helper_scope

      -- if object was passed through, we need to remove metatable
      if @props == helper_scope
        setmetatable @props, nil

      if props -- merge into newly parsed props, there should be no key conflicts so order doesn't matter
        for k,v in pairs props
          @props[k] = v

    super ...

    -- restore original props object
    @props = props

    return

  new: (props, ...) =>
    if @@prop_types
      @props, state = if is_type @@prop_types
        assert @@prop_types\transform props or {}
      elseif type(@@prop_types) == "table"
        -- lazily convert prop types
        @@prop_types = convert_prop_types @@, @@prop_types
        assert @@prop_types\transform props or {}
      else
        error "Got prop_types of unknown type"

      if render_props = state and state[RENDER_PROPS_KEY]
        @[RENDER_PROPS_KEY] = convert_prop_types @@, render_props

      -- TODO: should we have a method to copy items from props to self?
      -- if state
      --   for k, v in pairs state
      --     if type(k) == "string"
      --       @[k] = v

    else
      super props, ...


  -- unique ID for encloding element
  widget_id: _mark_direct =>
    unless @_widget_id
      @_widget_id = "#{@@widget_name!}_#{math.random 0, 10000000}"
    @_widget_id

  -- a selector that can be used to uniquely find the element on the page
  widget_selector: _mark_direct =>
    "'##{@widget_id!}'"

  js_init: _mark_direct (widget_params=nil) =>
    return nil, "widget does not have an @@es_module" unless rawget @@, "es_module"
    method_name = @@es_module_init_function_name!
    return nil, "no init method name" unless method_name

    "#{method_name}(#{@widget_selector!}, #{to_json widget_params});"

  widget_enclosing_attributes: _mark_direct =>
    {
      id: @widget_id!
      class: { @@widget_class_list! }
    }

  -- NOTE: load order: this will cause inner items to run their js_init before outer elements
  -- this is different than how I've previously done it, where outer runs before inner
  content: _mark_direct (fn=@inner_content) =>
    if @widget_enclosing_element == false
      fn @
    else
      element @_buffer, @widget_enclosing_element, @widget_enclosing_attributes!, -> fn @

    @render_js_init!

  render_js_init: _mark_direct =>
    js = @js_init!
    return unless js

    if @layout_opts
      @content_for "js_init", ->
        @_buffer\write js
        unless js\match ";%s*$"
          @_buffer\write ";"
    else
      element @_buffer, "script", { type: "text/javascript" }, ->
        @_buffer\write js


  inner_content: _mark_direct =>
